using System;
using System.Drawing;
using System.Reflection;
using HarmonyLib;
using Microsoft.VisualBasic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Adds a SEGODOT category to the original in-game Preferences window. The original window
    // still owns layout, fonts and input; buttons publish frontend actions through UiFeed.
    internal static class PreferencesTab
    {
        internal static void Install(Harmony harmony)
        {
            var draw = AccessTools.Method(typeof(TabPrefsWindowClass2), "dostuff");
            var click = AccessTools.Method(typeof(TabPrefsWindowClass2), "HandleMouseClick");
            if (draw != null)
                harmony.Patch(draw, postfix: new HarmonyMethod(typeof(PreferencesTab).GetMethod("Postfix",
                    BindingFlags.Static | BindingFlags.NonPublic)));
            if (click != null)
                harmony.Patch(click, prefix: new HarmonyMethod(typeof(PreferencesTab).GetMethod("Prefix",
                    BindingFlags.Static | BindingFlags.NonPublic)));
        }
        private static readonly string[] Labels =
        {
            "Load save...", "Reflow interface to window", "Toggle full screen",
            "Native map", "Strategic map", "Minimap on/off", "Battle reports",
            "Music on/off", "Refresh state", "Reconnect", "Open snapshot...", "WASD map panning"
        };
        private static readonly string[] Actions =
        {
            "load_save", "reflow", "fullscreen", "native_map", "strategic_map",
            "minimap", "battle_reports", "music", "refresh", "reconnect", "snapshot", "wasd_pan"
        };
        private const int ActionId = 21000;

        private static int CurrentCategory(TabPrefsWindowClass2 window)
        {
            var field = AccessTools.Field(typeof(TabPrefsWindowClass2), "currentCat");
            return field == null ? -1 : Convert.ToInt32(field.GetValue(window));
        }

        internal static bool IsOpen(TabPrefsWindowClass2 window) { return CurrentCategory(window) == Slot(window.game); }

        private static int Slot(GameClass game)
        {
            int count = 5;
            if (Conversion.Val(game.Data.Designer) >= 192 && game.allowNewGfx) count = 6;
            return count + 1;
        }

        static void Postfix(TabPrefsWindowClass2 __instance)
        {
            var game = __instance.game;
            if (game == null || game.Data == null) return;
            int slot = Slot(game);
            int offset = slot == 7 ? -12 : 0;
            int y = -20 + 40 * slot + offset;
            var graphics = Graphics.FromImage(__instance.OwnBitmap);
            try
            {
                int current = CurrentCategory(__instance);
                if (current == slot)
                    DrawMod.DrawBlockGradient(ref graphics, 35, y, 100, 40,
                        Color.FromArgb(0, 0, 0, 0), Color.FromArgb(96, 255, 255, 255));
                DrawMod.DrawTextColouredMarcCenter(ref graphics, "SEGODOT", game.MarcFont5, 75, y + 13, Color.White);
                using (var pen = new Pen(Color.FromArgb(180, 210, 200, 180)))
                    graphics.DrawLine(pen, 15, 20 + slot * 40 + offset, 135, 20 + slot * 40 + offset);
                var tab = new Rectangle(15, y, 120, 40);
                __instance.AddMouse(ref tab, "SEGODOT frontend settings",
                    "Open SEGODOT native frontend options", 1000 + slot);
                if (current != slot || NativeUi.Enabled) return;

                DrawMod.DrawTextColouredMarc(ref graphics, "SEGODOT NATIVE FRONTEND", game.MarcFont2, 200, 35, Color.White);
                DrawMod.DrawTextColouredMarc(ref graphics,
                    "These options control the Godot frontend; gameplay stays in the original engine.",
                    game.MarcFont4, 200, 62, Color.FromArgb(210, 210, 200, 170));
                for (int i = 0; i < Labels.Length; i++)
                {
                    int column = i / 6, row = i % 6;
                    int bx = 200 + column * 380, by = 100 + row * 30, bw = 340, bh = 26;
                    DrawMod.DrawBlock(ref graphics, bx, by, bw, bh, 30, 42, 58, 235);
                    DrawMod.DrawRectangle(ref graphics, bx, by, bw, bh, 132, 120, 88, 255);
                    DrawMod.DrawTextColouredMarc(ref graphics, Labels[i], game.MarcFont4, bx + 12, by + 4, Color.White);
                    var hit = new Rectangle(bx, by, bw, bh);
                    __instance.AddMouse(ref hit, Labels[i], "SEGODOT frontend action", ActionId + i);
                }
                DrawMod.DrawTextColouredMarc(ref graphics,
                    "Native map and strategic map use installed terrain textures. The original Sound tab controls audio.",
                    game.MarcFont4, 200, 278, Color.FromArgb(210, 210, 200, 170));
            }
            finally { graphics.Dispose(); }
        }

        static bool Prefix(TabPrefsWindowClass2 __instance, int x, int y, ref WindowReturnClass __result)
        {
            var game = __instance.game;
            if (game == null || game.Data == null) return true;
            if (CurrentCategory(__instance) != Slot(game)) return true;
            for (int i = __instance.MouseCounter; i >= 0; i--)
            {
                int data = __instance.MouseData[i];
                if (data < ActionId || data >= ActionId + Actions.Length) continue;
                var rect = __instance.MouseRect[i];
                if (x <= rect.X || x >= rect.X + rect.Width || y <= rect.Y || y >= rect.Y + rect.Height) continue;
                UiFeed.Publish(Actions[data - ActionId]);
                __result = new WindowReturnClass { Flag = true };
                return false;
            }
            return true;
        }
    }
}
