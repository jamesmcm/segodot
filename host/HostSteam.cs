using System;
using System.Runtime.InteropServices;
using WindowsApplication1;

// Use the user's installed native Steamworks library. No entitlement overrides or inferred DLC
// flags: ask Steam exactly as Form1.FinishUp does, before loading DLC-dependent saves.
internal static class HostSteam
{
    [DllImport("libdl.so.2")] private static extern IntPtr dlopen(string path, int flags);
    [DllImport("libdl.so.2")] private static extern IntPtr dlsym(IntPtr library, string name);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] [return: MarshalAs(UnmanagedType.I1)]
    private delegate bool Init();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate IntPtr Interface();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] [return: MarshalAs(UnmanagedType.I1)]
    private delegate bool Dlc(IntPtr apps, uint id);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate ulong Identity(IntPtr user);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate void Shutdown();
    private static T Function<T>(IntPtr library, string name) where T : class
    {
        IntPtr address = dlsym(library, name);
        if (address == IntPtr.Zero) throw new MissingMethodException(name);
        return Marshal.GetDelegateForFunctionPointer(address, typeof(T)) as T;
    }
    internal static void Initialize(GameClass game, string path)
    {
        game.Steam_playerId = ulong.MaxValue;
        if (String.IsNullOrEmpty(path))
        { Console.WriteLine("steam=unavailable (no native Steam API; DLC remains disabled)"); return; }
        Environment.SetEnvironmentVariable("SteamAppId", "1154840");
        Environment.SetEnvironmentVariable("SteamGameId", "1154840");
        IntPtr library = dlopen(path, 2);
        if (library == IntPtr.Zero) throw new InvalidOperationException("Could not load native Steam API: " + path);
        var init = Function<Init>(library, "SteamAPI_Init");
        if (!init())
        {
            // Native Steam is optional for the base game, just as when no API library
            // was found. Do not infer ownership or bypass the game's DLC save checks.
            Console.WriteLine("steam=unavailable (Steam is not running or cannot be reached; DLC remains disabled). Start Steam to enable owned DLC.");
            return;
        }
        try
        {
            IntPtr apps = Function<Interface>(library, "SteamAPI_SteamApps_v008")();
            if (apps == IntPtr.Zero) throw new InvalidOperationException("Steam apps interface unavailable.");
            var installed = Function<Dlc>(library, "SteamAPI_ISteamApps_BIsDlcInstalled");
            if (installed(apps, 2183640)) game.AddDLC(2);
            if (installed(apps, 3645760)) game.AddDLC(3);
            foreach (string version in new[] { "v023", "v022", "v021", "v020" })
            {
                if (dlsym(library, "SteamAPI_SteamUser_" + version) == IntPtr.Zero) continue;
                var user = Function<Interface>(library, "SteamAPI_SteamUser_" + version)();
                if (user != IntPtr.Zero) game.Steam_playerId = Function<Identity>(library, "SteamAPI_ISteamUser_GetSteamID")(user);
                break;
            }
            Console.WriteLine("steam=initialized oceans=" + game.CheckDLCpresent(2) + " republica=" + game.CheckDLCpresent(3));
            if (game.CheckDLCpresent(3))
            {
                game.BACKGROUND1MARC2 = BitmapStore.ReloadFile(game.BACKGROUND1MARC2, "shadow/politics/backgroundmarc2.png", true);
                game.SE1_REGIMEFRAME2 = BitmapStore.ReloadFile(game.SE1_REGIMEFRAME2, "shadow/politics/regimeframe2.png", true);
            }
            else if (game.CheckDLCpresent(2)) game.BACKGROUND1MARC2 = BitmapStore.ReloadFile(game.BACKGROUND1MARC2, "shadow/navyassets/backgroundmarc2.png", true);
        }
        finally { Function<Shutdown>(library, "SteamAPI_Shutdown")(); }
    }
}
