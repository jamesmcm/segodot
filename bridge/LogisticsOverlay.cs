using System;
using System.Collections.Generic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Semantic equivalent of CustomBitmapClass.DrawHex's LIS overlay. Values come
    // from the current player's original simulation arrays, never a second model.
    internal static class LogisticsOverlay
    {
        internal static object Inspect(GameClass game, HexClass hex)
        {
            if (game.Data.RuleVar[403] <= 0 || (game.Data.ShrowdOn && hex.get_SeeNow(game.Data.Turn) < 1)
                || hex.Regime < 0 || !game.HandyFunctionsObj.IsAlliedOrSelf(game.Data.Turn, hex.Regime)) return null;
            var rows = new List<object>();
            for (int direction = 0; direction < 7; direction++)
                rows.Add(GameAdapter.Obj("direction", direction,
                    "current", hex.LISpoints == null ? (object)null : Value(hex.LISpoints, direction),
                    "used", hex.LIShistory == null ? (object)null : Value(hex.LIShistory, direction),
                    "initial", hex.LIStotalHistory == null ? (object)null : Value(hex.LIStotalHistory, direction),
                    // Preview arrays may be stale before the original preview is enabled.
                    "preview", game.EditObj.layerLisPreview && hex.tempPreviewLIS != null ? (object)Value(hex.tempPreviewLIS, direction) : null));
            return GameAdapter.Obj("connections", rows, "preview_available", game.EditObj.layerLisPreview);
        }

        private static int Value(int[] values, int direction)
        { return values != null && direction < values.Length ? Math.Max(0, values[direction]) : 0; }
        private static int Width(int points)
        { return (int)Math.Round(Math.Sqrt(Math.Sqrt(Math.Max(0, points)))); }
        private static int[] Color(int percentage, bool organic = false)
        {
            if (percentage >= (organic ? 100 : 76)) return new[] { 0, 255, 0, 255 };
            if (percentage >= (organic ? 76 : 51)) return new[] { 225, 225, 0, 255 };
            if (percentage >= (organic ? 51 : 26)) return new[] { 0, 200, 255, 255 };
            if (percentage >= (organic ? 26 : 1)) return new[] { 255, 0, 0, 255 };
            return new[] { 0, 0, 0, 255 };
        }
        internal static object Describe(GameClass game, HexClass hex, int x, int y, int mapIndex)
        {
            int mode = GameAdapter.LogisticsMode(game), maximum = 0, assetMaximum = 0, centerPercentage = 0;
            var routes = new List<object>();
            if (mode == 0 || game.Data.RuleVar[403] <= 0 || game.EditObj.AIMoving) return null;
            for (int direction = 0; direction < 7; direction++)
            {
                HexClass other = null;
                if (direction < 6)
                {
                    var neighbor = game.HandyFunctionsObj.HexNeighbourSameMap(x, y, mapIndex, direction + 1);
                    if (neighbor.onmap) other = game.Data.MapObj[mapIndex].HexObj[neighbor.x, neighbor.y];
                }
                int capacity = Value(hex.LIStotalHistory, direction), points = 0, remaining = 0, percentage = 0;
                int organic = 0, organicPercent = 0, asset = 0;
                int[] color;
                switch (mode)
                {
                    case 1:
                        points = Value(hex.LISpoints, direction);
                        if (direction < 6)
                        {
                            points = Math.Min(points, Value(hex.LISpoints, 6));
                            if (other != null) points = Math.Min(points, Value(other.LISpoints, 6));
                        }
                        color = new[] { 0, 200, 0, 155 };
                        int availableMaximum = capacity > 0 ? Math.Max(maximum, points) : maximum;
                        if (direction < 6 && other != null && availableMaximum < Value(hex.LISpoints, 6) && availableMaximum < Value(other.LISpoints, 6))
                            color = new[] { 180, 180, 0, 155 };
                        break;
                    case 2:
                        points = Value(hex.LIShistory, direction);
                        organic = Value(hex.LISorganic, direction);
                        organicPercent = Value(hex.LISorganicPercentage, direction);
                        color = new[] { 255, 255, 255, 155 };
                        break;
                    case 3:
                        points = capacity;
                        color = new[] { 50, 50, 50, 100 };
                        int totalMaximum = capacity > 0 ? Math.Max(maximum, points) : maximum;
                        if (direction < 6 && other != null && totalMaximum < Value(hex.LIStotalHistory, 6) && totalMaximum < Value(other.LIStotalHistory, 6))
                            color = new[] { 100, 100, 0, 100 };
                        break;
                    case 4:
                        remaining = capacity - Value(hex.LIShistory, direction);
                        if (direction < 6)
                        {
                            remaining = Math.Min(remaining, Value(hex.LIStotalHistory, 6) - Value(hex.LIShistory, 6));
                            if (other != null) remaining = Math.Min(remaining, Value(other.LIStotalHistory, 6) - Value(other.LIShistory, 6));
                        }
                        percentage = capacity > 0 ? (int)Math.Round(100.0 * remaining / capacity) : 0;
                        points = capacity;
                        organic = Value(hex.LISorganic, direction);
                        organicPercent = Value(hex.LISorganicPercentage, 6);
                        color = Color(percentage);
                        break;
                    default:
                        points = Value(hex.tempPreviewLIS, direction);
                        if (direction < 6)
                        {
                            points = Math.Min(points, Value(hex.tempPreviewLIS, 6));
                            if (other != null)
                            {
                                points = Math.Min(points, Value(other.tempPreviewLIS, 6));
                                points = Math.Min(points, Value(other.tempPreviewLIS, (direction + 3) % 6));
                            }
                        }
                        capacity = points;
                        if (game.EditObj.layerLisOnlyAssetId > 0)
                        {
                            asset = Value(hex.tempPreviewAssetLIS, direction);
                            if (direction < 6 && !game.EditObj.layerLisOnlyAssetId_isSupplyBase)
                            {
                                asset = Math.Min(asset, Value(hex.tempPreviewAssetLIS, 6));
                                if (other != null) asset = Math.Min(asset, Value(other.tempPreviewAssetLIS, 6));
                            }
                        }
                        color = new[] { 140, 100, 140, 160 };
                        break;
                }
                if (capacity > 0) maximum = Math.Max(maximum, points);
                if (direction == 6 && (mode == 1 || mode == 5)) maximum = Math.Min(maximum, points);
                assetMaximum = Math.Max(assetMaximum, asset);
                if (direction == 6)
                {
                    if (mode == 5) assetMaximum = Math.Min(assetMaximum, asset);
                    centerPercentage = percentage;
                }
                if (points <= 0 && organic <= 0 && asset <= 0) continue;
                routes.Add(GameAdapter.Obj("direction", direction, "points", points, "capacity", capacity,
                    "width", Width(points), "color", color, "organic_width", mode == 4 && (points > 0 || organic > 0) ? 2 : Width(organic),
                    "organic_color", Color(organicPercent, true), "asset_width", Width(asset), "percentage", percentage));
            }
            string label = maximum > 0 ? (mode == 4 ? centerPercentage + "%" : maximum.ToString()) : "";
            int centralOrganic = Value(hex.LISorganicPercentage, 6);
            if (mode == 4 && maximum <= 0 && centralOrganic > 0) label = centralOrganic + "%";
            if (mode == 2 && maximum <= 0 && Value(hex.LISorganic, 6) > 0) label = Value(hex.LISorganic, 6).ToString();
            return GameAdapter.Obj("routes", routes, "label", label,
                "organic_label", mode == 4 && maximum > 0 && centralOrganic > 0 ? "(" + centralOrganic + "%)" : "",
                "asset_label", mode == 5 && assetMaximum > 0 ? (game.EditObj.layerLisOnlyAssetId_isSupplyBase ? "+" : "") + assetMaximum : "");
        }
    }
}
