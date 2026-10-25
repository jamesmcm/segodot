using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Text;
using HarmonyLib;

// Keep the original font/layout metrics, but do not ask libgdiplus to measure identical
// labels and paragraphs on every controller refresh. Out-parameter overloads stay original.
internal static class HostTextMetrics
{
    private static readonly object gate=new object();
    private static readonly Dictionary<string,SizeF> cache=new Dictionary<string,SizeF>();
    private sealed class FontKey { internal string Value; }
    private static readonly ConditionalWeakTable<Font,FontKey> fontKeys=new ConditionalWeakTable<Font,FontKey>();
    private static string Key(Font font)
    {
        // Font is immutable; identity caching avoids repeated libgdiplus family/style queries.
        return fontKeys.GetValue(font,value=>new FontKey {Value=value.Name+":"+value.Size.ToString("R",CultureInfo.InvariantCulture)+":"+(int)value.Style+":"+(int)value.Unit}).Value;
    }
    internal static long Hits,Misses;
    internal static void Install(Harmony harmony)
    {
        foreach(var method in typeof(Graphics).GetMethods(BindingFlags.Instance|BindingFlags.Public))
        {
            if(method.Name!="MeasureString" || method.ReturnType!=typeof(SizeF) || method.GetMethodBody()==null) continue;
            bool byref=false;foreach(var p in method.GetParameters()) byref|=p.ParameterType.IsByRef;
            if(!byref) harmony.Patch(method,prefix:new HarmonyMethod(typeof(HostTextMetrics),"Before"),postfix:new HarmonyMethod(typeof(HostTextMetrics),"After"));
        }
    }
    private static bool Before(Graphics __instance,MethodBase __originalMethod,object[] __args,ref SizeF __result,out string __state)
    {
        var key=new StringBuilder(__originalMethod.ToString());
        key.Append('|').Append((int)__instance.TextRenderingHint).Append('|').Append(__instance.TextContrast).Append('|').Append(__instance.DpiX).Append('|').Append(__instance.DpiY).Append('|').Append((int)__instance.PageUnit).Append('|').Append(__instance.PageScale);
        foreach(var argument in __args)
        {
            key.Append('|');
            var font=argument as Font;var format=argument as StringFormat;
            if(font!=null) key.Append(Key(font));
            else if(format!=null)
            {
                key.Append((int)format.FormatFlags).Append(':').Append((int)format.Alignment).Append(':').Append((int)format.LineAlignment).Append(':').Append((int)format.Trimming).Append(':').Append((int)format.HotkeyPrefix).Append(':').Append(format.DigitSubstitutionLanguage).Append(':').Append((int)format.DigitSubstitutionMethod);
                float offset;var tabs=format.GetTabStops(out offset);key.Append(':').Append(offset);foreach(float tab in tabs)key.Append(':').Append(tab);
            }
            else if(argument is string) {string text=(string)argument;key.Append(text.Length).Append(':').Append(text);}
            else key.Append(argument==null?"null":argument.ToString());
        }
        __state=key.ToString();
        lock(gate) { if(cache.TryGetValue(__state,out __result)) {Hits++;return false;} Misses++; }
        return true;
    }
    private static void After(string __state,SizeF __result)
    {if(__state!=null) lock(gate) {if(cache.Count>=8192)cache.Clear();cache[__state]=__result;}}
}
