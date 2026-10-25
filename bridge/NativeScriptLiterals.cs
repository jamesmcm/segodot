using System;
using System.Globalization;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // The original script entry points immediately return canonical integer literals.
    // Parse that exact subset once, without allocating a round-trip decimal string.
    // Every expression, unusual representation and large integer stays original.
    internal static class NativeScriptLiterals
    {
        internal static void Install(Harmony harmony)
        {
            if (Environment.GetEnvironmentVariable("SEGODOT_ORIGINAL_LITERALS") == "1") return;
            foreach (string method in new[] { "CheckLogicStringStart", "CheckLogicString2" })
                harmony.Patch(AccessTools.Method(typeof(EventRelatedClass),method),
                    prefix:new HarmonyMethod(typeof(NativeScriptLiterals),"Literal"));
        }
        private static bool Literal(string logicString,ref int __result)
        {
            if (!NativeUi.Enabled || String.IsNullOrEmpty(logicString)) return true;
            int start=logicString[0]=='-'?1:0, count=logicString.Length-start;
            if (count<1 || count>9 || (logicString[start]=='0' && (count>1 || start==1))) return true;
            if (start==1 && CultureInfo.CurrentCulture.NumberFormat.NegativeSign!="-") return true;
            int value=0;
            for (int i=start;i<logicString.Length;i++)
            {
                int digit=logicString[i]-'0';
                if (digit<0 || digit>9) return true;
                value=value*10+digit;
            }
            __result=start==1?-value:value;
            return false;
        }
    }
}
