using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Reflection;
using WindowsApplication1;

namespace Segodot.Bridge
{
    internal static class CounterSprites
    {
        private sealed class Entry { internal ulong Key,Body; internal long Revision,Generation; internal Bitmap Image; }
        private static readonly Dictionary<int,Entry> cache=new Dictionary<int,Entry>();
        private static readonly Dictionary<Type,FieldInfo[]> fields=new Dictionary<Type,FieldInfo[]>();
        private static readonly Dictionary<object,ulong> fingerprints=new Dictionary<object,ulong>();
        private static ulong display;
        private static string context="";
        private static long revision=-1, reuseFrom=-2, reuseThrough=-2;
        internal static long Built, Reused;
        internal static long Invalidations;
        internal static string LastInvalidation = "";
        internal static long BodyChanges, StyleChanges;
        internal static string LastViewChanges = "";
        private static readonly Dictionary<string,string> lastView=new Dictionary<string,string>();
        internal static string AssetId(int index) { return Workspace.Epoch+":unit:"+index+":"+cache[index].Generation; }
        internal static long Generation(int index) { return cache[index].Generation; }
        internal static void MovementRevision(long value)
        {
            if(value==reuseThrough+1) reuseThrough=value;
            else {reuseFrom=value-1;reuseThrough=value;}
        }
        internal static void PresentationRevision(long value) { MovementRevision(value); }
        internal static void Retain(List<int> visible)
        {
            var keep=new HashSet<int>(visible);var remove=new List<int>();
            foreach(var pair in cache) if(!keep.Contains(pair.Key)) {pair.Value.Image.Dispose();remove.Add(pair.Key);}
            foreach(int index in remove) cache.Remove(index);
        }
        internal static void Prepare(GameClass game)
        {
            fingerprints.Clear();
            display=14695981039346656037UL;
            var changes=new List<string>();
            foreach(string name in new[]{"HideUnit","PrefMinimalistCounter","ShowSameHistorical","ShowUnderHQ","LayerSupplyOn","LayerSupplyHQ","Zoom","AIMoving","RealTurn"})
            {
                object value=NativeUi.Field(game.EditObj,name);display=Value(display,value);
                string previous,current=Convert.ToString(value);
                if(lastView.TryGetValue(name,out previous) && previous!=current) changes.Add(name+":"+previous+"->"+current);
                lastView[name]=current;
            }
            if(changes.Count>0) LastViewChanges=String.Join(",",changes);
            string next=Workspace.Context(game);
            if(context!=next || (revision!=Workspace.Revision && !(reuseThrough==Workspace.Revision && revision>=reuseFrom && revision<=reuseThrough)))
            {
                Invalidations++;LastInvalidation=context!=next?"context":("revision "+revision+" -> "+Workspace.Revision+"; reusable "+reuseFrom+".."+reuseThrough);
                foreach(var entry in cache.Values) entry.Image.Dispose();
                cache.Clear();
            }
            context=next; revision=Workspace.Revision;
        }
        private static ulong Mix(ulong hash,ulong value) { unchecked {return (hash^value)*1099511628211UL;} }
        private static ulong Value(ulong hash,object value,int depth=0)
        {
            if(value==null) return Mix(hash,0);
            var type=value.GetType();
            if(type.IsPrimitive || type.IsEnum || value is decimal || value is string) return Mix(hash,unchecked((ulong)value.GetHashCode()));
            var array=value as Array;
            if(array!=null)
            { foreach(var item in array) hash=Value(hash,item,depth+1); return Mix(hash,(ulong)array.Length); }
            if(depth>0) return hash;
            ulong existing;
            if(!type.IsValueType && fingerprints.TryGetValue(value,out existing)) return Mix(hash,existing);
            FieldInfo[] members;
            if(!fields.TryGetValue(type,out members))
            {
                var selected=new List<FieldInfo>();
                foreach(var field in type.GetFields(BindingFlags.Public|BindingFlags.NonPublic|BindingFlags.Instance))
                    // CanUnitMove2 fills LastAP/LastMove lazily while drawing. Its
                    // actual boolean result is fingerprinted below; hashing its cache
                    // before that call invalidated virtually every own counter once.
                    if(!(type==typeof(UnitClass) && (field.Name=="LastAP" || field.Name=="LastMove"))
                        && !field.Name.StartsWith("Temp",StringComparison.OrdinalIgnoreCase) && !field.Name.StartsWith("Cache",StringComparison.OrdinalIgnoreCase) && (field.FieldType.IsPrimitive || field.FieldType.IsEnum || field.FieldType==typeof(string) || (field.FieldType.IsArray && (field.FieldType.GetElementType().IsPrimitive || field.FieldType.GetElementType().IsEnum)))) selected.Add(field);
                fields[type]=members=selected.ToArray();
            }
            ulong part=14695981039346656037UL;
            foreach(var field in members) part=Value(part,field.GetValue(value),depth+1);
            if(!type.IsValueType) fingerprints[value]=part;
            return Mix(hash,part);
        }
        internal static Bitmap Get(GameClass game,int index)
        {
            var unit=game.Data.UnitObj[index];
            Entry cached;
            cache.TryGetValue(index,out cached);
            // Selection does not mutate the world. Revalidate the expensive unit/SF/recon
            // fingerprint once per world revision, then vary only its presentation key.
            ulong body;
            if(cached!=null && cached.Revision==Workspace.Revision) body=cached.Body;
            else
            {
                body=Value(14695981039346656037UL,unit);
                // DrawUnit/DrawUnitBig read only the HQ's historical type and colour
                // for a subordinate counter. Stock/AP bookkeeping on an SHQ must
                // not regenerate every subordinate's identical image after a move.
                if(unit.HQ>=0)
                {
                    var hq=game.Data.UnitObj[unit.HQ];
                    body=Value(body,hq.Historical);body=Value(body,hq.Red);body=Value(body,hq.Green);body=Value(body,hq.Blue);
                    if(hq.Historical>=0) body=Value(body,game.Data.HistoricalUnitObj[hq.Historical].Type);
                }
                for(int i=0;i<=unit.SFCount;i++) if(unit.SFList[i]>=0) body=Value(body,game.Data.SFObj[unit.SFList[i]]);
                if(unit.Regime!=game.Data.Turn && game.Data.Round>0 && game.Data.FOWOn)
                    body=Value(body,game.HandyFunctionsObj.GetReconMinusHide(index,game.Data.Turn));
                body=Mix(body,game.HandyFunctionsObj.CanUnitMove2(index)?1UL:0UL);
                if(game.Data.RuleVar[983]>0) body=Mix(body,game.HandyFunctionsObj.CheckIfInCorrectFrontzone(index,unit.RealX(ref game),unit.RealY(ref game))?1UL:0UL);
            }
            ulong hash=Mix(body,display);
            int order=game.EditObj.OrderType;
            if(order!=0 && order!=1) { hash=Value(hash,order);hash=Value(hash,game.EditObj.OrderUnit);hash=Value(hash,game.EditObj.OrderTarget); }
            int selected=game.EditObj.UnitSelected;
            hash=Mix(hash,index==selected?1UL:0UL);
            if(selected>=0 && (game.EditObj.ShowSameHistorical || game.EditObj.ShowUnderHQ))
            {
                var selection=game.Data.UnitObj[selected];
                bool related=game.EditObj.ShowSameHistorical && ((unit.HQ>=0 && unit.HQ==selection.HQ && !unit.IsHQ) || index==selection.HQ);
                bool subordinate=game.EditObj.ShowUnderHQ && selection.IsHQ && unit.HQ==selected;
                hash=Mix(hash,related?1UL:0UL);hash=Mix(hash,subordinate?1UL:0UL);
            }
            if(cached!=null && cached.Key==hash) { cached.Revision=Workspace.Revision;Reused++;return cached.Image; }
            if(cached!=null) {if(cached.Body!=body) BodyChanges++;else StyleChanges++;}
            var image=new Bitmap(80,120,PixelFormat.Format32bppArgb);
            using(var graphics=Graphics.FromImage(image))
            {
                graphics.SetClip(new Rectangle(0,0,80,80));
                game.CustomBitmapObj.DrawUnitBig(index,false,graphics,0,0);
                graphics.SetClip(new Rectangle(0,80,40,40));
                game.CustomBitmapObj.DrawUnit(index,false,graphics,0,80);
            }
            if(cached!=null) cached.Image.Dispose();
            cache[index]=new Entry{Key=hash,Body=body,Revision=Workspace.Revision,Generation=++Built,Image=image};
            return image;
        }
    }
}
