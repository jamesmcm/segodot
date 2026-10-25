using System;
using System.Windows.Forms;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // The library host supplies a dispatcher instead of a Windows message loop. Kept empty in
    // the Proton oracle, allowing both runtimes to use exactly the same protocol and adapters.
    internal static class LibraryRuntime
    {
        internal static bool Enabled;
        internal static volatile bool QuitRequested, QuitResponseSent;
        internal static Action Wake;
        internal static Action<Form1, string, EventArgs> Input;
        internal static Action<string> Load;
        internal static string NativePath(string path)
        {
            return !Enabled && path.StartsWith("/") ? "Z:" + path.Replace('/', '\\') : path;
        }
    }
}
