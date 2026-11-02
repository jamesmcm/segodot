using System;
using System.Collections.Generic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Read-only movement advice. HQ power uses the original hypothetical-position
    // predictor; terrain factors are original troop data, never combat odds.
    internal static class UnitGuidance
    {
        internal static object Get(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!GameAdapter.Ready(game, form) || NativeDialogs.HasActive)
                throw new BridgeError("not_ready", "Movement guidance requires an idle human turn.");
            if (Workspace.Text(request, "context") != Workspace.Context(game))
                throw new BridgeError("stale_context", "Refresh movement guidance for the current turn.");
            int index = GameAdapter.Argument(request, "unit", -1);
            if (index < 0 || index > game.Data.UnitCounter)
                throw new BridgeError("invalid_argument", "Invalid formation.");
            var unit = game.Data.UnitObj[index];
            if (unit == null || unit.Regime != game.Data.Turn || unit.PreDef != -1 || unit.X < 0 || unit.Y < 0 || unit.OnBoard >= 0
                || Workspace.Text(request, "unit_key") != MovementOrders.UnitKey(game, index))
                throw new BridgeError("stale_context", "Select a deployed formation owned by the current player.");
            var profiles = new List<object>();
            var composition = new Dictionary<int, int>();
            for (int i = 0; i <= unit.SFCount; i++)
            {
                var sf = game.Data.SFObj[unit.SFList[i]];
                if (sf.Qty <= 0 || sf.Type < 0 || sf.Type > game.Data.SFTypeCounter) continue;
                int count;
                composition.TryGetValue(sf.Type, out count);
                composition[sf.Type] = count + sf.Qty;
            }
            foreach (var entry in composition)
            {
                var type = game.Data.SFTypeObj[entry.Key];
                var terrains = new List<object>();
                for (int t = 0; t <= game.Data.LandscapeTypeCounter; t++)
                    terrains.Add(GameAdapter.Obj("terrain", t,
                        "attack", type.CombatModAtt != null && t < type.CombatModAtt.Length ? (object)type.CombatModAtt[t] : null,
                        "defense", type.CombatModDef != null && t < type.CombatModDef.Length ? (object)type.CombatModDef[t] : null));
                profiles.Add(GameAdapter.Obj("type", entry.Key, "name", type.Name, "quantity", entry.Value,
                    "power", (double)entry.Value * Math.Max(0, type.PowerPts), "terrains", terrains));
            }
            object hq = null;
            int parent = unit.HQ;
            if (unit.Map == 0 && parent >= 0 && parent <= game.Data.UnitCounter && parent != index)
            {
                var command = game.Data.UnitObj[parent];
                if (command != null && command.IsHQ && command.Regime == game.Data.Turn && command.PreDef == -1
                    && command.Map == unit.Map && command.X >= 0 && command.Y >= 0 && command.OnBoard < 0)
                {
                    var cells = new List<int[]>();
                    int oldX = unit.TempX, oldY = unit.TempY, hqX = command.TempX, hqY = command.TempY;
                    int current = game.HandyFunctionsObj.Gethqpow(index);
                    try
                    {
                        // UseTemp is the game's own AI/planning entry point. Suppress an
                        // unrelated old HQ prediction and restore every scratch field.
                        command.TempX = command.TempY = -1;
                        var map = game.Data.MapObj[unit.Map];
                        for (int x = 0; x <= map.MapWidth; x++)
                            for (int y = 0; y <= map.MapHeight; y++)
                            {
                                var hex = map.HexObj[x, y];
                                if (game.Data.ShrowdOn && hex.get_SeeNow(game.Data.Turn) < 1 && hex.get_LastLT(game.Data.Turn) < 0) continue;
                                unit.TempX = x; unit.TempY = y;
                                cells.Add(new[] { x, y, game.HandyFunctionsObj.Gethqpow(index, true) });
                            }
                    }
                    finally { unit.TempX = oldX; unit.TempY = oldY; command.TempX = hqX; command.TempY = hqY; }
                    hq = GameAdapter.Obj("index", parent, "unit_key", MovementOrders.UnitKey(game, parent), "name", command.Name,
                        "x", command.X, "y", command.Y, "power", current, "full_power_distance", game.Data.RuleVar[73], "cells", cells);
                }
            }
            var entrenchment = new List<int[]>();
            if (unit.Map == 0)
            {
                int oldX = unit.TempX, oldY = unit.TempY;
                try
                {
                    var map = game.Data.MapObj[unit.Map];
                    for (int x = 0; x <= map.MapWidth; x++)
                        for (int y = 0; y <= map.MapHeight; y++)
                        {
                            // GetMinimumEntrench includes current city/asset terrain.
                            // Remembered hexes must not reveal changes to those assets.
                            if (game.Data.ShrowdOn && map.HexObj[x, y].get_SeeNow(game.Data.Turn) < 1) continue;
                            unit.TempX = x; unit.TempY = y;
                            int after = x == unit.X && y == unit.Y ? game.HandyFunctionsObj.GetAverageEntrench(index)
                                : game.HandyFunctionsObj.GetAverageEntrenchPredict(index, false);
                            entrenchment.Add(new[] { x, y, after });
                        }
                }
                finally { unit.TempX = oldX; unit.TempY = oldY; }
            }
            object fuel = MovementFuel.Get(game, index, GameAdapter.Argument(request, "forecast_steps", 0));
            if (fuel == null && game.Data.RuleVar[435] > 0 && game.HandyFunctionsObj.DoesUnitUseFuel(index))
            {
                int forecastAP = GameAdapter.Argument(request, "forecast_ap", 100);
                if (forecastAP < 0 || forecastAP > 9000) throw new BridgeError("invalid_argument", "Fuel forecast must be between 0 and 9000 AP.");
                var estimates = new int[101];
                for (int ap = 0; ap <= 100; ap++) estimates[ap] = Convert.ToInt32(game.HandyFunctionsObj.UnitFuelPrognosis(index, ap));
                fuel = GameAdapter.Obj("available", unit.Fuel, "by_ap", estimates, "forecast_ap", forecastAP,
                    "forecast_required", Convert.ToInt32(game.HandyFunctionsObj.UnitFuelPrognosis(index, forecastAP)),
                    "standard_move", unit.moveMode == 0);
            }
            return GameAdapter.Obj("context", Workspace.Context(game), "graphics_revision", Workspace.GraphicsRevision,
                "unit", index, "unit_key", MovementOrders.UnitKey(game, index), "x", unit.X, "y", unit.Y,
                "map", unit.Map, "hq", hq, "composition", profiles,
                "entrenchment", GameAdapter.Obj("current", game.HandyFunctionsObj.GetAverageEntrench(index), "cells", entrenchment), "fuel", fuel);
        }
    }
}
