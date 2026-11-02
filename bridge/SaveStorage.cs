using System;
using System.Collections.Generic;
using System.IO;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // One default for original Save controls, Ctrl+S, and automatic game saves.
    // Explicit absolute destinations chosen by the player remain authoritative.
    internal static class SaveStorage
    {
        internal static string DirectoryPath { get; private set; }

        internal static void Configure(Dictionary<string, object> config)
        {
            object value;
            string directory = config.TryGetValue("save_dir", out value) ? Convert.ToString(value) : "";
            if (String.IsNullOrWhiteSpace(directory))
                directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".segodot", "saves");
            DirectoryPath = Normalize(directory);
            Directory.CreateDirectory(DirectoryPath);
        }

        internal static void Apply(GameClass game)
        {
            if (String.IsNullOrEmpty(DirectoryPath)) return;
            game.AppPath_SAVEGAMES = DirectoryPath.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                + Path.DirectorySeparatorChar;
        }

        internal static bool IsGameFilter(string filter)
        {
            return filter != null && filter.IndexOf("*.se1", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        internal static string Selection(string path)
        {
            path = LibraryRuntime.NativePath(path);
            if (LibraryRuntime.Enabled) path = path.Replace('\\', '/');
            if (!Path.IsPathRooted(path)) path = Path.Combine(DirectoryPath, path);
            if (!path.EndsWith(".se1", StringComparison.OrdinalIgnoreCase)) path += ".se1";
            return Path.GetFullPath(path);
        }

        internal static string Normalize(string path)
        {
            path = LibraryRuntime.NativePath(path);
            return Path.GetFullPath(LibraryRuntime.Enabled ? path.Replace('\\', '/') : path);
        }
    }
}
