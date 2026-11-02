using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.CompilerServices;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // The original combat window restores a clean buffer before each effect frame.
    // That is a replacement, not another retained layer. Its final hit-removal
    // branch also needs a last restore when the animation list becomes empty.
    [HarmonyPatch(typeof(CombatResultWindowClass2), "handleTimer")]
    internal static class BattleAnimations
    {
        private sealed class Backdrop { internal Bitmap Source; }
        internal sealed class Frame
        {
            internal SimpleList List;
            internal bool HadEffects;
            internal Bitmap Buffer, Target;
        }
        private static readonly ConditionalWeakTable<Bitmap, Backdrop> backdrops = new ConditionalWeakTable<Bitmap, Backdrop>();

        internal static bool HasEffects(SimpleList list)
        {
            if (list == null) return false;
            for (int i = 0; i <= list.Counter; i++) if (list.Weight[i] >= 0) return true;
            return false;
        }

        internal static bool Active(GameClass game, Form1 form)
        {
            if (form.Screeny == null) return false;
            foreach (var window in Workspace.Windows(form))
                if (window is CombatResultWindowClass2 && !game.EditObj.CombatSim)
                {
                    if (HasEffects(NativeUi.Field(window, "animList") as SimpleList)) return true;
                    if (game.TempCombat != null && game.TempCombat.BattleEnded == 0
                        && (game.EditObj.AutoCombat || Object.Equals(NativeUi.Field(window, "playBattle"), true))) return true;
                }
            return false;
        }

        internal static bool IsBackdropRestore(Bitmap source, Bitmap target)
        {
            Backdrop backdrop;
            return target != null && backdrops.TryGetValue(target, out backdrop) && ReferenceEquals(source, backdrop.Source);
        }

        [HarmonyTranspiler]
        private static IEnumerable<CodeInstruction> RemoveByPosition(IEnumerable<CodeInstruction> instructions)
        {
            var removeId = AccessTools.Method(typeof(SimpleList), "Remove", new[] { typeof(int) });
            var removePosition = AccessTools.Method(typeof(SimpleList), "RemoveNr", new[] { typeof(int) });
            int replaced = 0;
            foreach (var instruction in instructions)
            {
                // The original loop passes its array position to Remove(tid),
                // which expects an individual ID. Most hit effects therefore
                // never leave the list. Keep the loop, fix only this overload.
                if (instruction.Calls(removeId)) { instruction.operand = removePosition; replaced++; }
                yield return instruction;
            }
            if (replaced != 1) throw new InvalidOperationException("Unsupported combat animation removal loop.");
        }

        [HarmonyPrefix]
        internal static void Before(CombatResultWindowClass2 __instance, out Frame __state)
        {
            var list = NativeUi.Field(__instance, "animList") as SimpleList;
            var buffer = NativeUi.Field(__instance, "bufferBitmap") as Bitmap;
            var target = __instance.OwnBitmap;
            __state = new Frame { List = list, HadEffects = HasEffects(list), Buffer = buffer, Target = target };
            if (target != null && buffer != null) backdrops.GetValue(target, _ => new Backdrop()).Source = buffer;
        }

        [HarmonyPostfix]
        internal static void After(CombatResultWindowClass2 __instance, Frame __state, WindowReturnClass __result)
        {
            var list = NativeUi.Field(__instance, "animList") as SimpleList;
            // A round/layout rebuild creates a new list and buffer. Never restore
            // an old round over it, or alter death sentinels used by the controller.
            if (!__state.HadEffects || !ReferenceEquals(list, __state.List) || HasEffects(list)
                || !ReferenceEquals(__state.Target, __instance.OwnBitmap) || __state.Buffer == null
                || !ReferenceEquals(__state.Buffer, NativeUi.Field(__instance, "bufferBitmap"))) return;
            if (NativeUi.Enabled) NativeUi.ReplaceCommands(__state.Buffer, __state.Target);
            else using (var graphics = Graphics.FromImage(__state.Target))
            {
                graphics.CompositingMode = System.Drawing.Drawing2D.CompositingMode.SourceCopy;
                graphics.DrawImageUnscaled(__state.Buffer, 0, 0);
            }
            if (__result != null) __result.SetFlag(true);
        }
    }
}
