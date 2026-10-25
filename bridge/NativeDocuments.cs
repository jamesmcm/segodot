using System;
using System.Collections.Generic;
using System.Globalization;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Threading;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Cache only the original parser's self-contained document output. Every consumer
    // gets independent elements/arrays; layout, values and original event handlers remain live.
    internal static class NativeDocuments
    {
        private struct Key : IEquatable<Key>
        {
            internal string Text; internal bool Gray; internal CultureInfo Culture;
            public bool Equals(Key other) {return Gray==other.Gray && ReferenceEquals(Culture,other.Culture) && Text==other.Text;}
            public override bool Equals(object other) {return other is Key && Equals((Key)other);}
            public override int GetHashCode() {return Text.GetHashCode() ^ RuntimeHelpers.GetHashCode(Culture) ^ (Gray?1:0);}
        }
        private sealed class Picture {internal int Event,Slot,Zoom,Width,Height;}
        private sealed class Template {internal UDSElement[] Elements;internal int Count;internal List<Picture> Pictures;}
        private sealed class Cache {internal readonly Dictionary<Key,Template> Values=new Dictionary<Key,Template>();internal int Bytes;}
        private struct State {internal bool Store;internal Key Key;}
        [ThreadStatic] private static Cache local;
        internal static long Hits, Parsed;
        private static Func<object,object> clone;
        internal static void Install(Harmony harmony)
        {
            if(Environment.GetEnvironmentVariable("SEGODOT_ORIGINAL_DOCUMENTS")=="1")return;
            // Refuse future element schemas with additional mutable reference fields.
            foreach(var field in typeof(UDSElement).GetFields(BindingFlags.Instance|BindingFlags.Public|BindingFlags.NonPublic))
                if(!field.FieldType.IsValueType && field.FieldType!=typeof(string) && field.FieldType!=typeof(int[]) && field.FieldType!=typeof(bool[]))return;
            clone=(Func<object,object>)Delegate.CreateDelegate(typeof(Func<object,object>),typeof(object).GetMethod("MemberwiseClone",BindingFlags.NonPublic|BindingFlags.Instance));
            harmony.Patch(AccessTools.Constructor(typeof(UDSData),new[]{typeof(string),typeof(bool)}),
                prefix:new HarmonyMethod(typeof(NativeDocuments),"Before"),postfix:new HarmonyMethod(typeof(NativeDocuments),"After"));
        }
        private static UDSElement[] Copy(UDSElement[] elements)
        {
            var copy=new UDSElement[elements.Length];
            for(int i=0;i<elements.Length;i++) if(elements[i]!=null)
            {
                var item=(UDSElement)clone(elements[i]);
                if(item.optiontempvar!=null)item.optiontempvar=(int[])item.optiontempvar.Clone();
                if(item.optiontempvarOn!=null)item.optiontempvarOn=(bool[])item.optiontempvarOn.Clone();
                copy[i]=item;
            }
            return copy;
        }
        private static bool Current(List<Picture> pictures)
        {
            try
            {
                foreach(var picture in pictures)
                {
                    int slot=picture.Event>=0?DrawMod.TGame.Data.EventPicNr[picture.Event]:picture.Slot;
                    if(slot!=picture.Slot || BitmapStore.GetWidth(slot,picture.Zoom)!=picture.Width || BitmapStore.Getheight(slot,picture.Zoom)!=picture.Height)return false;
                }
                return true;
            }
            catch {return false;}
        }
        private static bool Before(UDSData __instance,string __0,bool __1,out State __state)
        {
            __state=default(State);
            var culture=CultureInfo.CurrentCulture;
            if(!NativeUi.Enabled || __0==null || __0.Length>262144 || !culture.IsReadOnly)return true;
            var key=new Key {Text=__0,Gray=__1,Culture=culture};
            if(local==null)local=new Cache();
            Template value;
            if(local.Values.TryGetValue(key,out value) && Current(value.Pictures)) {__instance.element=Copy(value.Elements);__instance.elementCounter=value.Count;Interlocked.Increment(ref Hits);return false;}
            __state=new State {Store=true,Key=key};return true;
        }
        private static void After(UDSData __instance,State __state)
        {
            if(!__state.Store)return;
            Interlocked.Increment(ref Parsed);
            // Validate current picture mappings/dimensions on every reuse. Tables also
            // query current game rows during parsing and always stay on the original path.
            var pictures=new List<Picture>();
            try
            {
                foreach(var item in __instance.element)
                {
                    if(item==null)continue;
                    if(item.type==UDSType.Table)return;
                    if(item.type!=UDSType.PictureField || (item.eventPicture<0 && item.bitmapSlot<0))continue;
                    bool known=false;
                    foreach(var picture in pictures) if(picture.Event==item.eventPicture && (item.eventPicture>=0 || picture.Slot==item.bitmapSlot) && picture.Zoom==item.bitmapZoom) {known=true;break;}
                    if(known)continue;
                    int slot=item.eventPicture>=0?DrawMod.TGame.Data.EventPicNr[item.eventPicture]:item.bitmapSlot;
                    pictures.Add(new Picture {Event=item.eventPicture,Slot=slot,Zoom=item.bitmapZoom,Width=BitmapStore.GetWidth(slot,item.bitmapZoom),Height=BitmapStore.Getheight(slot,item.bitmapZoom)});
                }
            }
            catch {return;}
            int bytes=__state.Key.Text.Length*2+__instance.element.Length*8+(__instance.elementCounter+1)*3500;
            if(bytes>8388608)return;
            if(local.Values.Count>=8 || local.Bytes+bytes>8388608) {local.Values.Clear();local.Bytes=0;}
            Template previous;
            if(local.Values.TryGetValue(__state.Key,out previous)) {local.Values.Remove(__state.Key);local.Bytes=0;foreach(var entry in local.Values) local.Bytes+=entry.Key.Text.Length*2+entry.Value.Elements.Length*8+(entry.Value.Count+1)*3500;}
            local.Values[__state.Key]=new Template {Elements=Copy(__instance.element),Count=__instance.elementCounter,Pictures=pictures};local.Bytes+=bytes;
        }
    }
}
