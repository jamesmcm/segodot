using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;

namespace Segodot.Bridge
{
    // Keep a few immutable presentation snapshots, never simulation objects. A move
    // can replace changed hexes instead of shipping and validating the whole planet.
    internal static class NativeWorldDelta
    {
        private static readonly Queue<Dictionary<string,object>> snapshots=new Queue<Dictionary<string,object>>();
        private static int cachedHexes;
        private const int MaxHexes=65536;
        internal static Dictionary<string,object> Remember(Dictionary<string,object> snapshot)
        {
            if(NativeUi.Enabled)
            {
                int count=((IList)snapshot["hexes"]).Count;
                while(snapshots.Count>0 && (snapshots.Count>=3 || cachedHexes+count>MaxHexes))
                    cachedHexes-=((IList)snapshots.Dequeue()["hexes"]).Count;
                if(count<=MaxHexes) {snapshots.Enqueue(snapshot);cachedHexes+=count;}
            }
            return snapshot;
        }
        internal static object Describe(Dictionary<string,object> request,Dictionary<string,object> next)
        {
            object value;
            decimal wanted;
            if(!request.TryGetValue("known_snapshot_id",out value)
                || !Decimal.TryParse(Convert.ToString(value,CultureInfo.InvariantCulture),NumberStyles.Float,CultureInfo.InvariantCulture,out wanted)) return next;
            Dictionary<string,object> previous=null;
            foreach(var candidate in snapshots)
                if(Convert.ToDecimal(candidate["snapshot_id"])==wanted) {previous=candidate;break;}
            if(previous==null || !Equal(previous["context"],next["context"]) || !Equal(previous["map"],next["map"])) return next;
            var before=(IList)previous["hexes"];
            var after=(IList)next["hexes"];
            if(before.Count!=after.Count) return next;
            var changed=new List<object>();
            for(int index=0;index<after.Count;index++)
            {
                var oldHex=(Dictionary<string,object>)before[index];var newHex=(Dictionary<string,object>)after[index];
                var fields=new Dictionary<string,object>();var removed=new List<string>();
                foreach(var pair in newHex)
                {object old;if(!oldHex.TryGetValue(pair.Key,out old) || !Equal(old,pair.Value)) fields[pair.Key]=pair.Value;}
                foreach(string key in oldHex.Keys) if(!newHex.ContainsKey(key)) removed.Add(key);
                if(fields.Count>0 || removed.Count>0) changed.Add(GameAdapter.Obj("x",newHex["x"],"y",newHex["y"],"set",fields,"remove",removed));
            }
            var delta=new Dictionary<string,object>(next);
            delta["type"]="world_delta";delta["base_snapshot_id"]=previous["snapshot_id"];
            delta.Remove("hexes");delta["hex_changes"]=changed;
            return delta;
        }
        private static bool Equal(object left,object right)
        {
            if(ReferenceEquals(left,right)) return true;
            var a=left as IDictionary<string,object>;var b=right as IDictionary<string,object>;
            if(a!=null && b!=null)
            {
                if(a.Count!=b.Count) return false;
                foreach(var pair in a) {object value;if(!b.TryGetValue(pair.Key,out value) || !Equal(pair.Value,value)) return false;}
                return true;
            }
            var aa=left as IList;var bb=right as IList;
            if(aa!=null && bb!=null)
            {
                if(aa.Count!=bb.Count) return false;
                for(int i=0;i<aa.Count;i++) if(!Equal(aa[i],bb[i])) return false;
                return true;
            }
            return Object.Equals(left,right);
        }
    }
}
