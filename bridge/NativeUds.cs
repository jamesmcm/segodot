using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.CompilerServices;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // UDS is the original game's resolved document/control tree. Preserve its event
    // handlers, grouping and validation while Godot owns scrolling and widgets.
    internal static class NativeUds
    {
        private static int N(object part, string name) { return Convert.ToInt32(NativeUi.Field(part, name)); }
        internal static void Describe(UDSPartClass part, Dictionary<string, object> entry)
        {
            var paper = NativeUi.Field(part, "paper") as Bitmap;
            entry["type"] = "uds";
            entry["control_token"] = RuntimeHelpers.GetHashCode(part).ToString("x");
            entry["label"] = "";
            entry["art"] = NativeUi.DrawingCommands(paper);
            entry["content_height"] = Math.Max(N(part, "Height"), N(part, "maxY"));
            entry["scroll_y"] = part.curY;
            var controls = new List<object>();
            var captions = new List<object>();
            var game = NativeUi.Field(part, "game") as GameClass;
            for (int hit = 0; hit <= part.MouseCounter; hit++)
            {
                var rect = part.MouseRect[hit];
                int type = part.MouseType[hit], element = part.MouseData[hit];
                if (rect.Width < 1 || rect.Height < 1 || type < 0) continue;
                UDSElement data = part.dyn != null && element >= 0 && element <= part.dyn.elementCounter ? part.dyn.element[element] : null;
                var control = GameAdapter.Obj("hit", hit, "type", type == 3 ? "slider" : type == 2 ? "flag" : "button",
                    "rect", new[] { rect.X, rect.Y + part.curY, rect.Width, rect.Height },
                    "label", part.MouseTitle[hit] ?? "", "description", part.MouseText[hit] ?? "",
                    "enabled", data == null || data.grayed == 0);
                if (data != null)
                {
                    control["element"] = element; control["key"] = data.key ?? "";
                    control["min"] = data.minvalue; control["max"] = data.maxvalue;
                    control["group"] = data.group;
                    control["value"] = data.value ?? "0"; control["checked"] = data.flagged;
                    if (type == 3 && game != null)
                    {
                        int fontIndex = game.AddDynFont(data.fontName, data.fontSize, data.fontStyle);
                        var font = game.DynFont[fontIndex];
                        captions.Add(GameAdapter.Obj("text", (data.texty ?? "").Replace("<value>", data.value ?? "0"),
                            "x", data.x, "y", data.y, "width", data.w, "font_px", font.SizeInPoints * 96f / 72f,
                            "font_family", font.Name, "bold", font.Bold, "italic", font.Italic,
                            "color", new[] { data.color.R / 255f, data.color.G / 255f, data.color.B / 255f, data.color.A == 0 ? 1f : data.color.A / 255f }));
                    }
                }
                controls.Add(control);
            }
            entry["uds_controls"] = controls;
            entry["uds_captions"] = captions;
            var elements = new List<object>();
            if (part.dyn != null) for (int i = 0; i <= part.dyn.elementCounter; i++)
            {
                var e = part.dyn.element[i];
                if (e.hidden) continue;
                elements.Add(GameAdapter.Obj("index", i, "type", e.type.ToString(), "text", e.texty ?? "", "key", e.key ?? "",
                    "value", e.value ?? "", "rect", new[] { e.x, e.y, e.w, e.h }, "font", e.fontName ?? "", "font_size", e.fontSize));
            }
            entry["uds_elements"] = elements;
        }
        internal static void Apply(GameClass game, Form1 form, UDSPartClass part, int originX, int originY, Dictionary<string, object> request)
        {
            int scroll = GameAdapter.Argument(request, "scroll_y", part.curY);
            part.curY = Math.Max(0, Math.Min(scroll, Math.Max(0, N(part, "maxY") - N(part, "Height"))));
            part.Paint(); // The original adjusts its hit rectangles to curY here.
            int hit = GameAdapter.Argument(request, "hit", -1);
            if (hit < 0 || hit > part.MouseCounter) throw new BridgeError("invalid_argument", "Unknown document control.");
            var rect = part.MouseRect[hit];
            int type = part.MouseType[hit], index = part.MouseData[hit];
            int y = originY + Math.Max(1, Math.Min(N(part, "Height") - 2, rect.Y + rect.Height / 2));
            if (type == 3)
            {
                var e = part.dyn.element[index];
                int value = GameAdapter.Argument(request, "value", e.minvalue);
                if (value < e.minvalue || value > e.maxvalue) throw new BridgeError("invalid_argument", "Slider value outside original limits.");
                if (e.grayed != 0) throw new BridgeError("invalid_argument", "This slider is disabled.");
                // A pixel coordinate cannot represent every original slider value. In
                // particular low salaries land inside the left-arrow hit area. Feed the
                // requested value through an original one-step arrow action instead: it
                // still runs AdjustSliders, grouping and the mouse-up event, exactly once.
                bool decrease = value == e.minvalue && e.maxvalue > e.minvalue;
                string previous = e.value;
                e.value = Convert.ToString(decrease ? value + 1 : value - 1);
                int x = originX + (decrease ? rect.X + rect.Height / 2 : rect.Right - rect.Height / 2);
                try { Workspace.Click(form, x, y, 1); }
                catch { e.value = previous; throw; }
            }
            else Workspace.Click(form, originX + rect.X + Math.Max(1, rect.Width / 2), y, 1);
            if (NativeUi.Field(part, "game") != null)
            {
                part.MakeBitmap();
                NativeUi.SetField(part, "lastY", 0);
                part.Paint();
            }
        }
    }
}
