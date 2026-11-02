using System;
using System.Collections.Generic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Shadow Empire's ExecuteMovement uses RuleVar[407] SFTypeVar item/quantity
    // pairs, not the older Unit.Fuel counter. Export deterministic consumption
    // bounds; never run movement or draw random numbers to make a forecast.
    internal static class MovementFuel
    {
        internal static object Get(GameClass game, int index, int forecastSteps)
        {
            if (game.Data.RuleVar[407] <= 0) return null;
            if (forecastSteps < 0 || forecastSteps > 9000)
                throw new BridgeError("invalid_argument", "Fuel forecast must be between 0 and 9000 route hexes.");
            var unit = game.Data.UnitObj[index];
            int slot = (int)Math.Round(game.Data.RuleVar[407]);
            var rates = new Dictionary<int, List<double>>();
            for (int s = 0; s <= unit.SFCount; s++)
            {
                var sf = game.Data.SFObj[unit.SFList[s]];
                var type = game.Data.SFTypeObj[sf.Type];
                if (type.Theater == 2 && game.HandyFunctionsObj.HasUnitNavySF(index)) continue;
                if (sf.Qty <= 0 || type.SFTypeVar == null || slot < 0 || slot + 1 >= type.SFTypeVar.Length) continue;
                int item = type.SFTypeVar[slot], quantity = type.SFTypeVar[slot + 1];
                if (item <= 0 || quantity <= 0) continue;
                List<double> values;
                if (!rates.TryGetValue(item, out values)) rates[item] = values = new List<double>();
                values.Add((double)sf.Qty * quantity / (type.Theater == 2 ? 20.0 : 10.0));
            }
            var items = new List<object>();
            int tableIndex = game.HandyFunctionsObj.GetStringListByID(game.EventRelatedObj.CheckStringlistID("SE_Data", 149, 0, 0));
            foreach (var entry in rates)
            {
                string name = "Movement item " + entry.Key;
                if (tableIndex >= 0)
                {
                    var table = game.Data.StringListObj[tableIndex];
                    for (int row = 0; row <= table.Length; row++)
                        if (table.Data[row, 0] == entry.Key.ToString()) { name = table.Data[row, 1]; break; }
                }
                var bySteps = new List<double[]>();
                for (int steps = 0; steps <= 250; steps++) bySteps.Add(Bounds(entry.Value, steps));
                items.Add(GameAdapter.Obj("id", entry.Key, "name", name,
                    "available", unit.items == null ? 0 : unit.items.list.FindWeight(entry.Key),
                    "by_steps", bySteps, "forecast_steps", forecastSteps, "forecast", Bounds(entry.Value, forecastSteps)));
            }
            return items.Count == 0 ? null : GameAdapter.Obj("kind", "items", "items", items);
        }

        // mean, lower/upper for a single original route, then lower/upper when a
        // frontend plan executes each hex separately. Rounding occurs per SF.
        internal static double[] Bounds(List<double> perHex, int steps)
        {
            double mean = 0, low = 0, high = 0, queuedLow = 0, queuedHigh = 0;
            foreach (double rate in perHex)
            {
                double exact = rate * steps;
                // Normalize tiny binary rounding errors at integer boundaries.
                if (Math.Abs(exact - Math.Round(exact)) < 1e-9) exact = Math.Round(exact);
                mean += exact; low += Math.Floor(exact); high += Math.Ceiling(exact);
                queuedLow += Math.Floor(rate) * steps; queuedHigh += Math.Ceiling(rate) * steps;
            }
            return new[] { mean, low, high, queuedLow, queuedHigh };
        }
    }
}
