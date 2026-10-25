using HarmonyLib;
using Microsoft.VisualBasic;

namespace Segodot.Bridge
{
    // Original turn scripts repeatedly parse short integer table cells through VB Val.
    // This exact subset needs no locale handling, allocations or general VB parser.
    // Decimal/hex/exponent/type-suffix/whitespace inputs still use the original routine.
    internal static class NativeNumbers
    {
        internal static void Install(Harmony harmony)
        {
            harmony.Patch(AccessTools.Method(typeof(Conversion),"Val",new[]{typeof(string)}),
                prefix:new HarmonyMethod(typeof(NativeNumbers),"ValPrefix"));
        }
        internal static bool TryInteger(string text,out double result)
        {
            result=0;
            if(text==null || text.Length==0) return false;
            int start=text[0]=='-'?1:0, count=text.Length-start;
            if(count<1 || count>9) return false;
            int value=0;
            for(int i=start;i<text.Length;i++)
            {
                int digit=text[i]-'0';
                if(digit<0 || digit>9) return false;
                value=value*10+digit;
            }
            result=start==1?-(double)value:(double)value;
            return true;
        }
        private static bool ValPrefix(string __0,ref double __result)
        { return !NativeUi.Enabled || !TryInteger(__0,out __result); }
    }
}
