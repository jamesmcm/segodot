using System;
using System.Collections.Generic;
using Microsoft.VisualBasic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    internal static class MapDetails
    {
        internal static void Add(GameClass game, HexClass hex, int x, int y, int mapIndex, Dictionary<string, object> result)
        {
            if (game.EditObj.ShowLISRange && game.EditObj.TempSup != null && mapIndex < game.EditObj.TempSup.Length
                && game.EditObj.TempSup[mapIndex] != null && game.HandyFunctionsObj.IsAlliedOrSelf(game.Data.Turn, hex.Regime))
                result["operational_logistics"] = game.EditObj.TempSup[mapIndex].Value[x, y];
            AddScenery(game,hex,x,y,mapIndex,result,hex.Regime);
        }
        internal static void AddScenery(GameClass game,HexClass hex,int x,int y,int mapIndex,Dictionary<string,object> result,int owner)
        {
            if (game.Data.RuleVar[401] > 0 && !String.IsNullOrEmpty(game.Data.TempString[742]) && !String.IsNullOrEmpty(game.Data.TempString[743]))
                result["zone"] = (int)Math.Round(Conversion.Val(game.EventRelatedObj.CheckLibVarHex(x, y, game.Data.TempString[742], game.Data.TempString[743])));
            result["small_label"] = hex.SmallLabel ?? "";
            result["small_label_type"] = hex.SmallLabelType;
            var sprites = new List<object>();
            TerrainOverlay(game,hex,x,y,mapIndex,sprites);
            // The original special overlays include Free Folk settlements, perks and assets.
            Special(game, hex, x, y, mapIndex, hex.SpecialType2, hex.SpecialSprite2, false, sprites,owner);
            Special(game, hex, x, y, mapIndex, hex.SpecialType3, hex.SpecialSprite3, false, sprites,owner);
            Special(game, hex, x, y, mapIndex, hex.SpecialType, hex.SpecialSprite, true, sprites,owner);
            if (hex.Location >= 0 && hex.Location <= game.Data.LocCounter)
            {
                var location = game.Data.LocObj[hex.Location];
                var type = game.Data.LocTypeObj[location.Type];
                int graphic=type.SmallGraphic>=0?type.SmallGraphic:type.ExtraGraphic;
                if (graphic >= 0 && graphic < game.Data.SmallPicNr.Length)
                {
                    int bitmap=game.Data.SmallPicNr[graphic];
                    int row=type.SmallGraphic>=0 && type.SmallGraphicSpecialMode==1?Math.Max(0,type.SmallGraphicSpecialData):0;
                    Sprite(game,bitmap,0,row,new[]{1f,1f,1f,1f},sprites);
                    if(type.SmallGraphic>=0 && type.SmallGraphicSpecialMode==1 && owner>=0)
                    {
                        var r=game.Data.RegimeObj[owner];
                        Sprite(game,bitmap,1,row,new[]{(r.Red+128)/384f,(r.Green+128)/384f,(r.Blue+128)/384f,1f},sprites);
                    }
                }
                if(location.tempAirfieldLevel>0 && game.Data.SmallPicNr.Length>72) Sprite(game,game.Data.SmallPicNr[72],0,0,new[]{1f,1f,1f,1f},sprites);
            }
            result["map_sprites"] = sprites;
        }
        private static void TerrainOverlay(GameClass game,HexClass hex,int x,int y,int mapIndex,List<object> output)
        {
            var terrain=game.Data.LandscapeTypeObj[hex.LandscapeType];
            int sprite=hex.SpriteNr;
            if(sprite<0 || sprite>terrain.BasicSpriteCounter || (!terrain.PlotLast[sprite] && !terrain.PlotBeforeRiver[sprite])) return;
            int bitmap=terrain.BasicSpriteID2[sprite];
            if(bitmap<=0) return;
            int variants=BitmapStore.GetWidth(bitmap,1)/128;
            int seed=(int)Math.Round((y*game.Data.MapObj[mapIndex].MapWidth+x)*100.423+x);
            int variant=variants>1?new Random(seed).Next(0,variants-1):0;
            Sprite(game,bitmap,variant,0,new[]{1f,1f,1f,1f},output);
        }
        private static void Special(GameClass game, HexClass hex, int x, int y, int mapIndex, int type, int sprite, bool terrain, List<object> output,int owner)
        {
            if (sprite < 0) return;
            int bitmap = -1;
            if (type >= 0)
            {
                if (!terrain || type > game.Data.LandscapeTypeCounter || sprite > game.Data.LandscapeTypeObj[type].BasicSpriteCounter) return;
                bitmap = game.Data.LandscapeTypeObj[type].BasicSpriteID[sprite];
            }
            else if (sprite < game.Data.SmallPicNr.Length) bitmap = game.Data.SmallPicNr[sprite];
            if (bitmap < 0) return;
            int width = BitmapStore.GetWidth(bitmap, 1), height = BitmapStore.Getheight(bitmap, 1);
            int variants = width / 128;
            int seed = (int)Math.Round((y * game.Data.MapObj[mapIndex].MapWidth + x) * 100.423 + x);
            int variant = variants > 1 ? new Random(seed).Next(0, variants - 1) : 0;
            if (height > 96 && hex.Location >= 0) return;
            Sprite(game, bitmap, variant, 0, new[] { 1f, 1f, 1f, 1f }, output);
            if (height > 96)
            {
                var tint = new[] { 1f, 1f, 1f, 1f };
                if (owner >= 0)
                {
                    var regime = game.Data.RegimeObj[owner];
                    tint[0] = (Math.Min(255, regime.Red + 50) + 511) / 767f;
                    tint[1] = (Math.Min(255, regime.Green + 50) + 511) / 767f;
                    tint[2] = (Math.Min(255, regime.Blue + 50) + 511) / 767f;
                }
                Sprite(game, bitmap, variant, 1, tint, output);
            }
        }
        private static void Sprite(GameClass game, int bitmap, int column, int row, float[] tint, List<object> output)
        {
            if (bitmap < 0) return;
            output.Add(GameAdapter.Obj("path", RenderManifest.Big(BitmapStore.GetFileName(bitmap)),
                "source", new[] { column * 128, row * 96, 128, 96 }, "color", tint));
        }
    }
}
