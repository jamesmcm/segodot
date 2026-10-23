using System;
using System.Collections.Generic;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // The original "All" filter disables creation. Keep its filtering semantics, but let
    // New Blueprint ask for a concrete model type and then call the original design routine.
    internal static class BlueprintUi
    {
        internal static void Install(Harmony harmony)
        {
            harmony.Patch(AccessTools.Method(typeof(SpecialWindowClass8), "DoStuff"),
                postfix: new HarmonyMethod(typeof(BlueprintUi), "Draw"));
            harmony.Patch(AccessTools.Method(typeof(SpecialWindowClass8), "HandleMouseClick"),
                prefix: new HarmonyMethod(typeof(BlueprintUi), "Click"));
        }
        private static int[] Array(WindowClass window, string name)
        { return (int[])AccessTools.Field(typeof(WindowClass), name).GetValue(window); }
        private static int DisabledSlot(SpecialWindowClass8 window)
        {
            int id = (int)AccessTools.Field(typeof(SpecialWindowClass8), "newIdB").GetValue(window);
            return id > 0 ? window.SubpartNr(id) : -1;
        }
        private static void Draw(SpecialWindowClass8 __instance)
        {
            int slot = DisabledSlot(__instance);
            if (slot < 0) return;
            int x = Array(__instance, "SubPartX")[slot], y = Array(__instance, "SubPartY")[slot];
            // Replace the part in place; keep its original ID, position and flag lifecycle.
            __instance.SubPartList[slot].Dispose();
            __instance.SubPartList[slot] = new TextButtonPartClass("New Blueprint...", 240,
                "Choose a Model Type and create a new Blueprint", ref __instance.OwnBitmap,
                x, y, false, false, 35, 13, __instance.game.MarcFont4, true, true);
        }
        private static bool Click(SpecialWindowClass8 __instance, int x, int y, int b, ref WindowReturnClass __result)
        {
            int slot = DisabledSlot(__instance);
            if (slot < 0 || b != 1) return true;
            int px = Array(__instance, "SubPartX")[slot], py = Array(__instance, "SubPartY")[slot];
            if (x <= px || y <= py || x >= px + 240 || y >= py + 35) return true;
            var list = (ListClass)AccessTools.Field(typeof(SpecialWindowClass8), "list2Obj").GetValue(__instance);
            var choices = new List<object>();
            for (int row = 0; row <= list.ListCount; row++)
                if (list.ListData[row] > 0)
                    choices.Add(GameAdapter.Obj("id", list.ListData[row].ToString(), "text", list.ListName[row]));
            string result = NativeDialogs.Choose("New Blueprint", "Choose the Model Type for the new Blueprint.", choices);
            var returned = new WindowReturnClass();
            int type;
            if (Int32.TryParse(result, out type))
            {
                bool valid = false;
                foreach (Dictionary<string, object> choice in choices) if ((string)choice["id"] == result) valid = true;
                if (valid)
                {
                    __instance.game.EditObj.se1_blueprintModelTypeID = type;
                    __instance.NewBluePrint();
                    __instance.DoStuff();
                    returned.SetFlag(true);
                    returned.AddCommand(4, 67);
                }
            }
            __result = returned;
            return false;
        }
    }
}
