using System;
using System.Collections.Generic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // A generated planet exists before the first human turn. Expose a read-only
    // snapshot on demand for the explicit preview window; setup itself has no map
    // background. The frontend uses the same native terrain assets as normal play.
    internal static class NativePreview
    {
        internal static bool Active(Form1 form)
        {
            return form != null && form.Screeny is RandomScreenClass2;
        }

        internal static bool Available(GameClass game, Form1 form)
        {
            if (!Active(form) || game == null || game.Data == null) return false;
            int index = game.EditObj.MapSelected;
            return index >= 0 && index <= game.Data.MapCounter && index < game.Data.MapObj.Length
                && game.Data.MapObj[index] != null && game.Data.MapObj[index].HexObj != null;
        }

        internal static object Get(GameClass game, Form1 form)
        {
            if (!Available(game, form))
                return GameAdapter.Obj("available", false, "reason", "planet_not_generated");
            int mapIndex = game.EditObj.MapSelected;
            var map = game.Data.MapObj[mapIndex];
            int width = map.HexObj.GetLength(0), height = map.HexObj.GetLength(1);
            if (width < 1 || height < 1)
                return GameAdapter.Obj("available", false, "reason", "planet_not_generated");
            int player = game.Data.Turn;
            if (player < 0 || player > game.Data.RegimeCounter || game.Data.RegimeObj[player] == null)
                player = game.Data.RegimeCounter >= 0 && game.Data.RegimeObj[0] != null ? 0 : -1;
            // DrawHex uses RealTurn, but deliberately has no observer before round 1.
            // MiniMapPart.Paint explicitly displays "Shrouded Map" at round zero.
            int observer = game.Data.Round == 0 ? -1 : game.EditObj.RealTurn;
            if (observer < 0 || observer > game.Data.RegimeCounter) observer = -1;
            bool shrouded = game.Data.Round == 0 && game.Data.ShrowdOn;
            var knownRegimes = new HashSet<int>();
            var hexes = new List<object>(width * height);
            for (int y = 0; y < height; y++)
                for (int x = 0; x < width; x++)
                {
                    var hex = map.HexObj[x, y];
                    if (hex == null) continue;
                    bool visible = !game.Data.ShrowdOn || (observer >= 0 && hex.get_SeeNow(observer) > 0);
                    int terrain = visible ? hex.LandscapeType : observer >= 0 ? hex.get_LastLT(observer) : -1;
                    int owner = visible ? hex.Regime : terrain >= 0 ? hex.get_LastReg(observer) : -1;
                    var entry = GameAdapter.Obj("x", x, "y", y,
                        "visibility", visible ? "visible" : terrain >= 0 ? "remembered" : "unknown",
                        "terrain", terrain, "regime", owner,
                        "sprite", visible ? hex.SpriteNr : terrain >= 0 ? hex.get_LastSpr(observer) : -1);
                    hexes.Add(entry);
                    if (owner >= 0) knownRegimes.Add(owner);
                    if (!visible) continue;
                    entry["roads"] = hex.RoadType.Clone();
                    entry["rivers"] = hex.RiverType.Clone();
                    MapDetails.AddScenery(game, hex, x, y, mapIndex, entry, hex.Regime);
                    // Generation scripts use the original two map-label rows for
                    // elevation, climate and population statistics at each stage.
                    var labels = new List<object>();
                    if (!String.IsNullOrEmpty(hex.LabelText1))
                        labels.Add(GameAdapter.Obj("text", hex.LabelText1, "type", hex.LabelType1, "row", 0));
                    if (!String.IsNullOrEmpty(hex.LabelText2))
                        labels.Add(GameAdapter.Obj("text", hex.LabelText2, "type", hex.LabelType2, "row", 1));
                    if (labels.Count > 0) entry["generation_labels"] = labels;
                    if (!String.IsNullOrEmpty(hex.Name)) entry["name"] = hex.Name;
                    if (hex.Location >= 0 && hex.Location <= game.Data.LocCounter
                        && hex.Location < game.Data.LocObj.Length && game.Data.LocObj[hex.Location] != null)
                    {
                        var location = game.Data.LocObj[hex.Location];
                        entry["location"] = location.Name ?? "";
                        entry["is_city"] = location.Type >= 0 && location.Type < game.Data.LocTypeObj.Length
                            && game.Data.LocTypeObj[location.Type] != null
                            && game.Data.LocTypeObj[location.Type].MaxProd > 0;
                    }
                }
            var terrains = new List<object>();
            for (int i = 0; i <= game.Data.LandscapeTypeCounter && i < game.Data.LandscapeTypeObj.Length; i++)
                if (game.Data.LandscapeTypeObj[i] != null)
                    terrains.Add(GameAdapter.Obj("index", i, "name", game.Data.LandscapeTypeObj[i].Name));
            // Export political colours only for regimes present in the permitted view.
            var regimes = new List<object>();
            for (int i = 0; i <= game.Data.RegimeCounter && i < game.Data.RegimeObj.Length; i++)
            {
                var regime = game.Data.RegimeObj[i];
                if (regime != null && knownRegimes.Contains(i))
                    regimes.Add(GameAdapter.Obj("index", i, "name", regime.Name,
                        "color", new[] { regime.Red, regime.Green, regime.Blue }));
            }
            return GameAdapter.Obj("available", true, "type", "snapshot", "protocol", 1,
                "source", "preview", "preview", true, "read_only", true,
                "shroud", game.Data.ShrowdOn, "fog_of_war", game.Data.FOWOn, "shrouded", shrouded,
                "snapshot_id", 0, "round", game.Data.Round, "player_regime", player,
                "context", Workspace.Context(game), "graphics_revision", Workspace.GraphicsRevision,
                "selected_unit", -1,
                "camera", new[] { game.CornerX, game.CornerY, game.EditObj.Zoom },
                "layers", GameAdapter.Obj("units", false, "labels", game.EditObj.ShowLabel,
                    "grid", game.EditObj.HexRasterOn, "regime_colors", game.EditObj.RegimeColoring),
                "map", GameAdapter.Obj("index", mapIndex, "name", map.Name, "width", width, "height", height,
                    "wrap_x", map.MapLoop, "coordinates", "odd-q"),
                "hexes", hexes, "units", new object[0], "contacts", new object[0],
                "terrains", terrains, "regimes", regimes);
        }
    }
}
