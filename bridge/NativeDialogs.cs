using System;
using System.Collections.Generic;
using System.Drawing;
using System.Reflection;
using System.IO;
using System.Runtime.CompilerServices;
using System.Threading;
using System.Windows.Forms;
using HarmonyLib;
using Microsoft.VisualBasic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // VB text/confirmation prompts are handled by Godot while retaining synchronous game semantics.
    internal static class NativeDialogs
    {
        private static Dictionary<string, object> active;
        private static string answer;
        private static Form currentForm;
        private static string currentFormId;
        private static readonly Dictionary<string, Control> controls = new Dictionary<string, Control>();
        private sealed class ColorValue { internal Color Color = Color.White; }
        private static readonly ConditionalWeakTable<ColorDialog, ColorValue> colors = new ConditionalWeakTable<ColorDialog, ColorValue>();
        internal static bool HasActive
        {
            get
            {
                if (active != null) return true;
                if (LibraryRuntime.Enabled) return false;
                foreach (Form f in Application.OpenForms)
                    if (f.Modal && f.Visible && !(f is Form1)) return true;
                return false;
            }
        }

        internal static object Query()
        {
            if (active != null) return active;
            if (LibraryRuntime.Enabled) return GameAdapter.Obj("active", false);
            Form modal = null;
            foreach (Form f in Application.OpenForms)
                if (f.Modal && f.Visible && !(f is Form1)) modal = f;
            if (modal == null) { currentForm = null; return GameAdapter.Obj("active", false); }
            if (!ReferenceEquals(modal, currentForm))
            { currentForm = modal; currentFormId = Guid.NewGuid().ToString("N"); }
            controls.Clear();
            var entries = new List<object>();
            Collect(modal, entries);
            return GameAdapter.Obj("active", true, "dialog_id", currentFormId, "kind", "form", "title", modal.Text, "controls", entries);
        }

        private static void Collect(Control parent, List<object> entries)
        {
            foreach (Control c in parent.Controls)
            {
                if (!c.Visible) continue;
                string id = controls.Count.ToString();
                string kind = c is Button ? "button" : c is TextBoxBase ? "text" : c is Label ? "label"
                    : c is ComboBox ? "choice" : c is CheckBox ? "check" : c is NumericUpDown ? "number" : "";
                if (kind != "")
                {
                    controls[id] = c;
                    var item = GameAdapter.Obj("id", id, "kind", kind, "text", c.Text, "enabled", c.Enabled);
                    if (c is TextBoxBase) item["read_only"] = ((TextBoxBase)c).ReadOnly;
                    if (c is CheckBox) item["checked"] = ((CheckBox)c).Checked;
                    if (c is NumericUpDown) { var n = (NumericUpDown)c; item["min"] = n.Minimum; item["max"] = n.Maximum; item["value"] = n.Value; }
                    if (c is ComboBox)
                    {
                        var combo = (ComboBox)c; var options = new List<string>();
                        foreach (object option in combo.Items) options.Add(Convert.ToString(option));
                        item["items"] = options; item["selected"] = combo.SelectedIndex;
                    }
                    entries.Add(item);
                }
                if (c.HasChildren) Collect(c, entries);
            }
        }

        internal static object Respond(Dictionary<string, object> request)
        {
            string id = Workspace.Text(request, "dialog_id");
            if (!Workspace.AllowWrite)
            {
                string dismiss = Workspace.Text(request, "button");
                bool acknowledgement = active != null && active["kind"].ToString() == "message"
                    && ((List<object>)active["buttons"]).Count == 1 && dismiss == "1";
                bool allowed = active != null ? dismiss == "2" || dismiss == "7" || acknowledgement : dismiss == "close";
                if (!allowed)
                    throw new BridgeError("read_only", "This session only permits dismissing native dialogs.");
            }
            if (active != null)
            {
                if ((string)active["dialog_id"] != id) throw new BridgeError("stale_dialog", "This dialog is no longer active.");
                if (answer != null) throw new BridgeError("stale_dialog", "This dialog has already been answered.");
                string button = Workspace.Text(request, "button");
                var allowed = (List<object>)active["buttons"];
                bool found = false;
                foreach (Dictionary<string, object> b in allowed) if ((string)b["id"] == button) found = true;
                if (!found) throw new BridgeError("invalid_argument", "Unknown dialog button.");
                object text;
                bool textResult = active["kind"].ToString() == "input" || active["kind"].ToString() == "file"
                    || active["kind"].ToString() == "choice" || active["kind"].ToString() == "color";
                answer = textResult ? button == "1" && request.TryGetValue("text", out text) && text is string ? (string)text : "" : button;
                return GameAdapter.Obj("status", "answered");
            }
            Query();
            if (currentForm == null || currentFormId != id) throw new BridgeError("stale_dialog", "This dialog closed or changed.");
            object values;
            if (Workspace.AllowWrite && request.TryGetValue("values", out values) && values is Dictionary<string, object>)
                foreach (var pair in (Dictionary<string, object>)values)
                {
                    Control control;
                    if (!controls.TryGetValue(pair.Key, out control) || !control.Enabled) continue;
                    if (control is TextBoxBase && !((TextBoxBase)control).ReadOnly) control.Text = Convert.ToString(pair.Value);
                    else if (control is ComboBox)
                    { int index = Convert.ToInt32(pair.Value); if (index >= -1 && index < ((ComboBox)control).Items.Count) ((ComboBox)control).SelectedIndex = index; }
                    else if (control is CheckBox) ((CheckBox)control).Checked = Convert.ToBoolean(pair.Value);
                    else if (control is NumericUpDown)
                    { var n = (NumericUpDown)control; decimal value = Convert.ToDecimal(pair.Value); if (value >= n.Minimum && value <= n.Maximum) n.Value = value; }
                }
            string clicked = Workspace.Text(request, "button");
            if (clicked == "close") currentForm.Close();
            else
            {
                Control button;
                if (!controls.TryGetValue(clicked, out button) || !(button is Button) || !button.Enabled)
                    throw new BridgeError("invalid_argument", "Unknown or disabled dialog button.");
                ((Button)button).PerformClick();
            }
            Workspace.Revision++;
            return GameAdapter.Obj("status", "answered");
        }

        internal static string Show(string prompt, string title, string defaultValue, MsgBoxStyle style, bool input)
        {
            var buttons = new List<object>();
            string[][] sets = { new[] { "1:OK" }, new[] { "1:OK", "2:Cancel" }, new[] { "3:Abort", "4:Retry", "5:Ignore" },
                new[] { "6:Yes", "7:No", "2:Cancel" }, new[] { "6:Yes", "7:No" }, new[] { "4:Retry", "2:Cancel" } };
            foreach (string b in sets[input ? 1 : Math.Min(5, (int)style & 15)])
            { string[] pair = b.Split(':'); buttons.Add(GameAdapter.Obj("id", pair[0], "text", pair[1])); }
            active = GameAdapter.Obj("active", true, "dialog_id", Guid.NewGuid().ToString("N"), "kind", input ? "input" : "message",
                "title", title, "prompt", prompt, "default", defaultValue, "buttons", buttons,
                "default_button", ((Dictionary<string, object>)buttons[Math.Min(buttons.Count - 1, ((int)style & 0x300) >> 8)])["id"]);
            answer = null;
            return Wait(input);
        }

        internal static bool ChooseColor(ColorDialog dialog)
        {
            var current = ColorOf(dialog);
            active = GameAdapter.Obj("active", true, "dialog_id", Guid.NewGuid().ToString("N"),
                "kind", "color", "title", "Choose colour",
                "color", new[] { current.R, current.G, current.B },
                "buttons", new List<object> { GameAdapter.Obj("id", "1", "text", "Select"), GameAdapter.Obj("id", "2", "text", "Cancel") });
            answer = null;
            string value = Wait(true);
            if (String.IsNullOrEmpty(value)) return false;
            int red, green, blue;
            if (!ParseColor(value, out red, out green, out blue)) return false;
            ColorOf(dialog, Color.FromArgb(255, red, green, blue));
            return true;
        }

        internal static Color ColorOf(ColorDialog dialog)
        {
            ColorValue value;
            if (dialog == null) return Color.White;
            return colors.TryGetValue(dialog, out value) ? value.Color : Color.White;
        }

        internal static Color ColorOf(ColorDialog dialog, Color? set)
        {
            var value = colors.GetValue(dialog, _ => new ColorValue());
            if (set.HasValue) value.Color = set.Value;
            return value.Color;
        }

        // ColorDialog's WinForms implementation owns a real Control tree. The windowless
        // host never initializes it, so Color is stored beside the uninitialized shell.
        internal static bool ColorGetPrefix(ColorDialog __instance, ref Color __result)
        {
            __result = ColorOf(__instance);
            return false;
        }

        internal static bool ColorSetPrefix(ColorDialog __instance, Color value)
        {
            ColorOf(__instance, value);
            return false;
        }

        private static bool ParseColor(string value, out int red, out int green, out int blue)
        {
            red = green = blue = 0;
            value = value.Trim().TrimStart('#');
            if (value.Length == 6 || value.Length == 8)
            {
                if (value.Length == 8) value = value.Substring(2);
                int packed;
                if (Int32.TryParse(value, System.Globalization.NumberStyles.HexNumber,
                    System.Globalization.CultureInfo.InvariantCulture, out packed))
                {
                    red = (packed >> 16) & 255; green = (packed >> 8) & 255; blue = packed & 255;
                    return true;
                }
                return false;
            }
            string[] parts = value.Split(new[] { ',', ';', ' ' }, StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length != 3) return false;
            return Int32.TryParse(parts[0], out red) && Int32.TryParse(parts[1], out green) && Int32.TryParse(parts[2], out blue)
                && red >= 0 && red <= 255 && green >= 0 && green <= 255 && blue >= 0 && blue <= 255;
        }

        internal static string Choose(string title, string prompt, List<object> choices)
        {
            active = GameAdapter.Obj("active", true, "dialog_id", Guid.NewGuid().ToString("N"),
                "kind", "choice", "title", title, "prompt", prompt, "choices", choices,
                "buttons", new List<object> { GameAdapter.Obj("id", "1", "text", "Create"), GameAdapter.Obj("id", "2", "text", "Cancel") });
            answer = null;
            return Wait(true);
        }

        internal static bool ChooseFile(FileDialog dialog)
        {
            string result = ChoosePath(dialog.Title, dialog.InitialDirectory, dialog.FileName, dialog.Filter, dialog is SaveFileDialog);
            if (String.IsNullOrEmpty(result)) return false;
            result = LibraryRuntime.NativePath(result);
            // Original loads unzip/re-zip files. File picking must never pass an original user save to that code.
            if (dialog is OpenFileDialog && result.EndsWith(".se1", StringComparison.OrdinalIgnoreCase))
            {
                string directory = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "savedgames");
                Directory.CreateDirectory(directory);
                string copy = Path.Combine(directory, "segodot-picked-" + Guid.NewGuid().ToString("N") + ".se1");
                File.Copy(result, copy);
                FrontendState.PrepareLoad(result);
                result = copy;
            }
            dialog.FileName = result;
            return true;
        }

        internal static string ChoosePath(string title, string directory, string filename, string filter, bool save)
        {
            bool gameSave = save && SaveStorage.IsGameFilter(filter);
            if (gameSave && !String.IsNullOrEmpty(SaveStorage.DirectoryPath)) directory = SaveStorage.DirectoryPath;
            active = GameAdapter.Obj("active", true, "dialog_id", Guid.NewGuid().ToString("N"), "kind", "file",
                "title", title, "directory", directory, "filename", filename,
                "filter", filter, "save", save,
                "buttons", new List<object> { GameAdapter.Obj("id", "1", "text", "Select"), GameAdapter.Obj("id", "2", "text", "Cancel") });
            answer = null;
            string result = Wait(true);
            return gameSave && !String.IsNullOrEmpty(result) ? SaveStorage.Selection(result) : result;
        }

        private static string Wait(bool input)
        {
            Form1 form = DrawMod.TGame.FormRef;
            bool busy = form.Buisy;
            form.Buisy = true;
            try
            {
                // The normal Windows message loop stays alive; only the dialog channel can act during this wait.
                DateTime deadline = DateTime.UtcNow.AddMinutes(10);
                while (answer == null && DateTime.UtcNow < deadline && !form.IsDisposed)
                { Application.DoEvents(); GameLoopPatch.PumpDialog(); Thread.Sleep(10); }
                string result = answer ?? (input ? "" : "2");
                return result;
            }
            finally { active = null; answer = null; form.Buisy = busy; }
        }
    }

    [HarmonyPatch(typeof(FileDialog), "RunDialog")]
    internal static class FileDialogPatch
    {
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static bool Prefix(FileDialog __instance, ref bool __result)
        {
            if (!Transport.Listening || DrawMod.TGame == null || DrawMod.TGame.FormRef == null) return true;
            __result = NativeDialogs.ChooseFile(__instance);
            return false;
        }
    }

    [HarmonyPatch(typeof(Interaction), "InputBox")]
    internal static class InputBoxPatch
    {
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static bool Prefix(string __0, string __1, string __2, ref string __result)
        {
            if (!Transport.Listening || DrawMod.TGame == null || DrawMod.TGame.FormRef == null) return true;
            __result = NativeDialogs.Show(__0, __1, __2, MsgBoxStyle.OkCancel, true);
            return false;
        }
    }

    [HarmonyPatch(typeof(Interaction), "MsgBox")]
    internal static class MessageBoxPatch
    {
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static bool Prefix(object __0, MsgBoxStyle __1, object __2, ref MsgBoxResult __result)
        {
            if (!Transport.Listening || DrawMod.TGame == null || DrawMod.TGame.FormRef == null) return true;
            __result = (MsgBoxResult)Int32.Parse(NativeDialogs.Show(Convert.ToString(__0), Convert.ToString(__2), "", __1, false));
            return false;
        }
    }
}
