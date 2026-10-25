using System;
using System.Collections.Generic;
using System.Drawing;
using System.Security.Cryptography;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Read only the original history controller's observer-filtered matrices. Never
    // substitute the current simulation's units while an AI turn is in progress.
    internal static class NativeHistory
    {
        private static readonly Dictionary<string, Bitmap> sprites = new Dictionary<string, Bitmap>();
        private static readonly Queue<string> spriteOrder = new Queue<string>();
        private static int atlasSlot;
        private const int PageSize = 4096;
        private static string lastContext = "", lastFrameId = "";
        private static int lastStep = -1;
        private static object lastOwnerMatrix, lastForceMatrix;
        private static int[] lastOwnerValues;
        internal static bool Active(Form1 form) { return form != null && form.Screeny is HistoryScreenClass2; }
        internal static object Get(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!Active(form)) throw new BridgeError("not_ready", "History is not displayed.");
            HistoryWindowClass2 controller = null;
            foreach (var window in Workspace.Windows(form)) if (window is HistoryWindowClass2) { controller = (HistoryWindowClass2)window; break; }
            int mapIndex = game.EditObj.MapSelected;
            if (controller == null || game.EditObj.HisOwner == null || game.EditObj.HisOwner[mapIndex] == null)
                throw new BridgeError("not_ready", "The history controller is preparing its map.");
            var edit = game.EditObj;
            var map = game.Data.MapObj[mapIndex];
            int observer = Convert.ToInt32(NativeUi.Field(controller, "Turny"));
            string context = Workspace.Epoch + ":history:" + controller.GetHashCode() + ":" + observer + ":" + mapIndex;
            string previous = request.ContainsKey("last_frame_id") ? Convert.ToString(request["last_frame_id"]) : "";
            // Only the original history controller mutates these observer-filtered
            // matrices, on Forward/StartSit. Unchanged polls need no map scan or hash.
            bool sameFrame = context == lastContext && controller.Curstep == lastStep
                && ReferenceEquals(lastOwnerMatrix, edit.HisOwner[mapIndex])
                && ReferenceEquals(lastForceMatrix, edit.HisForce[mapIndex]);
            if (sameFrame && previous == lastFrameId)
                return GameAdapter.Obj("context",context,"frame_id",lastFrameId,"unchanged",true,
                    "step",controller.Curstep,"steps",controller.EndStep,"playing",controller.AutoPlay,"observer",observer);
            int width = map.MapWidth + 1, height = map.MapHeight + 1;
            var values = new int[width * height * 6];
            int at = 0;
            for (int y = 0; y < height; y++) for (int x = 0; x < width; x++)
            {
                values[at++] = edit.HisOwner[mapIndex].Value[x,y];
                values[at++] = edit.HisForce[mapIndex].Value[x,y];
                values[at++] = edit.HisHis[mapIndex].Value[x,y];
                values[at++] = edit.HisSFType[mapIndex].Value[x,y];
                values[at++] = edit.HisDepth[mapIndex].Value[x,y];
                values[at++] = x + y * width;
            }
            var bytes = new byte[values.Length * 4]; Buffer.BlockCopy(values,0,bytes,0,bytes.Length);
            string hash; using (var sha = SHA256.Create()) hash = Convert.ToBase64String(sha.ComputeHash(bytes));
            string id = context + ":" + controller.Curstep + ":" + hash;
            var result = GameAdapter.Obj("context",context,"frame_id",id,"unchanged",previous == id,
                "step",controller.Curstep,"steps",controller.EndStep,"playing",controller.AutoPlay,"observer",observer,
                "focus",new[] { edit.HisHotX,edit.HisHotY },"summary",edit.HisInfoString ?? "",
                "camera",new[] { game.CornerX,game.CornerY,edit.Zoom },
                "attack_type",edit.HisAttackType,"attack_directions",edit.HisNeighbour==null?new int[6]:edit.HisNeighbour.data);
            if (previous == id) return result;
            var tokens = new List<object>();
            var cells = new List<int[]>();
            var owners = new List<object>();
            bool delta = context == lastContext && previous == lastFrameId && lastOwnerValues != null
                && lastOwnerValues.Length == width * height * 4;
            var ownerValues = new int[width * height * 4];
            var knownOwners = new HashSet<int>();knownOwners.Add(observer);
            for (int y = 0; y < height; y++) for (int x = 0; x < width; x++)
            {
                int offset = (x + y * width) * 6;
                int owner = values[offset], force = values[offset+1], historical = values[offset+2], type = values[offset+3], depth = values[offset+4];
                if(owner>=0) knownOwners.Add(owner);
                var hex = map.HexObj[x,y];
                bool visible = owner >= -1 && (!game.Data.ShrowdOn || hex.get_SeeNow(observer)>0);
                int landscape = owner < -1 ? -1 : visible ? hex.LandscapeType : hex.get_LastLT(observer);
                int sprite = visible ? hex.SpriteNr : hex.get_LastSpr(observer), seen = visible ? 1 : 0;
                int oi = (x + y * width) * 4;
                ownerValues[oi] = owner; ownerValues[oi+1] = landscape; ownerValues[oi+2] = sprite; ownerValues[oi+3] = seen;
                if (!delta || lastOwnerValues[oi] != owner || lastOwnerValues[oi+1] != landscape
                    || lastOwnerValues[oi+2] != sprite || lastOwnerValues[oi+3] != seen)
                    owners.Add(new[] {x,y,owner,landscape,sprite,seen});
                if (owner < -1 || depth < 1 || (force < 0 && force != -9999)) continue;
                cells.Add(new[]{x,y,owner,force,historical,type,depth});
            }
            var atlases=new List<object>();
            atlasSlot=1-atlasSlot;
            // Counter composition is local to this thread. Disabling NativeUi.Enabled
            // globally also re-enabled GDI work on the concurrently running AI thread.
            bool compose=NativeUi.ComposeArt,capture=NativeUi.CaptureScene,raw=NativeUi.RawArtwork;
            NativeUi.ComposeArt=true;NativeUi.CaptureScene=false;NativeUi.RawArtwork=true;
            try
            {
                for(int start=0;start<cells.Count;start+=PageSize)
                {
                    int count=Math.Min(PageSize,cells.Count-start),page=start/PageSize;
                    using(var atlas=new Bitmap(640,40*((count+15)/16),System.Drawing.Imaging.PixelFormat.Format32bppArgb))
                    {
                        using(var graphics=Graphics.FromImage(atlas))
                            for(int index=0;index<count;index++)
                            {
                                var cell=cells[start+index];
                                int dx=index%16*40,dy=index/16*40;
                                graphics.SetClip(new Rectangle(dx,dy,40,40));
                                graphics.DrawImageUnscaled(Sprite(game,observer,cell[4],cell[3],cell[2],cell[5]),dx,dy);
                                tokens.Add(GameAdapter.Obj("x",cell[0],"y",cell[1],"atlas",page,"rect",new[]{dx,dy,40,40},
                                    "depth",cell[4]>=0 || cell[3]==-9999?cell[6]:1));
                            }
                        string path="segodot-cache/history-"+page+"-"+atlasSlot+".rgba";
                        Workspace.PublishPixels(path,Workspace.RgbaPixels(atlas,false));
                        atlases.Add(GameAdapter.Obj("rgba_path",path,"width",atlas.Width,"height",atlas.Height));
                    }
                }
            }
            finally {NativeUi.ComposeArt=compose;NativeUi.CaptureScene=capture;NativeUi.RawArtwork=raw;}
            result["atlases"]=atlases;
            var knownRegimes = new List<object>();
            foreach(int owner in knownOwners) if(owner>=0 && owner<=game.Data.RegimeCounter)
            {var r=game.Data.RegimeObj[owner];knownRegimes.Add(GameAdapter.Obj("index",owner,"name",r.Name,"color",new[]{r.Red,r.Green,r.Blue}));}
            result["regimes"] = knownRegimes;
            result["tokens"] = tokens; result["owners"] = owners;
            result["owners_full"] = !delta;
            if (!previous.StartsWith(context + ":",StringComparison.Ordinal))
            {
                result["world"] = BaseWorld(game,observer,mapIndex,context,values);
                var manifest = (Dictionary<string,object>)RenderManifest.Get(game,form);
                manifest["context"] = context;
                result["manifest"] = manifest;
            }
            lastContext = context; lastFrameId = id; lastStep = controller.Curstep;
            lastOwnerMatrix = edit.HisOwner[mapIndex]; lastForceMatrix = edit.HisForce[mapIndex];
            lastOwnerValues = ownerValues;
            return result;
        }
        private static Bitmap Sprite(GameClass game,int observer,int historical,int force,int owner,int type)
        {
            string key=Workspace.Epoch+":"+observer+":"+historical+":"+force+":"+owner+":"+type;
            Bitmap tile;
            if(sprites.TryGetValue(key,out tile)) return tile;
            tile=new Bitmap(40,40,System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using(var graphics=Graphics.FromImage(tile))
            {
                if(historical>=0 || force==-9999) game.CustomBitmapObj.DrawUnit(-1,false,graphics,0,0,false,historical,force,owner);
                else graphics.DrawImage(game.CustomBitmapObj.DrawHistoryForce(owner,force,type),new Rectangle(0,0,40,40));
            }
            if(sprites.Count>=2048)
            {string oldest=spriteOrder.Dequeue();sprites[oldest].Dispose();sprites.Remove(oldest);}
            sprites[key]=tile;spriteOrder.Enqueue(key);
            return tile;
        }
        private static object BaseWorld(GameClass game,int observer,int mapIndex,string context,int[] values)
        {
            var map = game.Data.MapObj[mapIndex]; var hexes = new List<object>(); var known = new HashSet<int>(); known.Add(observer);
            for (int y=0;y<=map.MapHeight;y++) for(int x=0;x<=map.MapWidth;x++)
            {
                int owner = values[(x+y*(map.MapWidth+1))*6];
                var hex = map.HexObj[x,y];
                bool visible = owner >= -1 && (!game.Data.ShrowdOn || hex.get_SeeNow(observer)>0);
                int terrain = owner < -1 ? -1 : visible ? hex.LandscapeType : hex.get_LastLT(observer);
                if(owner>=0) known.Add(owner);
                var entry = GameAdapter.Obj("x",x,"y",y,"terrain",terrain,"regime",owner,
                    "visibility",terrain<0?"unknown":visible?"visible":"remembered","sprite",visible?hex.SpriteNr:hex.get_LastSpr(observer));
                if (terrain>=0) { entry["roads"]=hex.RoadType;entry["rivers"]=hex.RiverType;entry["small_label"]=hex.SmallLabel??"";entry["small_label_type"]=hex.SmallLabelType; }
                if(visible) MapDetails.AddScenery(game,hex,x,y,mapIndex,entry,owner);
                hexes.Add(entry);
            }
            var terrains = new List<object>();
            for(int i=0;i<=game.Data.LandscapeTypeCounter;i++) terrains.Add(GameAdapter.Obj("index",i,"name",game.Data.LandscapeTypeObj[i].Name));
            var regimes = new List<object>();
            foreach(int index in known) if(index>=0 && index<=game.Data.RegimeCounter)
            {var r=game.Data.RegimeObj[index];regimes.Add(GameAdapter.Obj("index",index,"name",r.Name,"color",new[]{r.Red,r.Green,r.Blue}));}
            return GameAdapter.Obj("protocol",1,"type","snapshot","source","history","context",context,"graphics_revision",context,
                "camera",new[] {game.CornerX,game.CornerY,game.EditObj.Zoom},
                "snapshot_id",0,"round",game.Data.Round,"player_regime",observer,"read_only",true,"selected_unit",-1,
                "map",GameAdapter.Obj("index",mapIndex,"name",map.Name,"width",map.MapWidth+1,"height",map.MapHeight+1,"wrap_x",map.MapLoop,"coordinates","odd-q"),
                "hexes",hexes,"terrains",terrains,"regimes",regimes,"units",new object[0],"contacts",new object[0]);
        }
    }
}
