using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Windows;
using System.Windows.Interop;
using Windows.Security.Credentials.UI;

namespace CleanPage.Windows;

/// Proves it's the person signed in to this computer before Hidden opens (Dec 29, 2026; same feature as the Mac's
/// Touch ID or password). Windows Hello first: face, fingerprint or the PIN, whichever the person set up. If Hello
/// isn't set up, the Windows sign-in password in Windows' own credentials window, checked with LogonUser for the
/// current account. If neither can be used, Hidden opens without asking (as Photos does on a phone with no passcode).
/// The password is never kept, written down or logged.
public static class Unlock
{
    public static async void Ask(Window owner, string reason, Action<bool> done)
    {
        bool? hello = await TryHello(owner, reason);
        if (hello is bool ok) { done(ok); return; }
        done(AskPassword(owner, reason));
    }

    /// True or false when Windows Hello answered; null when it isn't set up or can't be used here.
    static async Task<bool?> TryHello(Window owner, string reason)
    {
        try
        {
            var availability = await UserConsentVerifier.CheckAvailabilityAsync();
            if (availability != UserConsentVerifierAvailability.Available) return null;
            var hwnd = new WindowInteropHelper(owner).Handle;
            var result = await UserConsentVerifierInterop.RequestVerificationForWindowAsync(hwnd, "Clean Page: " + reason);
            return result switch
            {
                UserConsentVerificationResult.Verified => true,
                UserConsentVerificationResult.Canceled or UserConsentVerificationResult.RetriesExhausted or UserConsentVerificationResult.DeviceBusy => false,
                _ => null,       // DeviceNotPresent, NotConfiguredForUser, DisabledByPolicy
            };
        }
        catch (Exception e)
        {
            ProblemLog.Note("Windows Hello couldn't be used", e);
            return null;
        }
    }

    // ---- the Windows password ----

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct CREDUI_INFO
    {
        public int cbSize;
        public IntPtr hwndParent;
        public string pszMessageText;
        public string pszCaptionText;
        public IntPtr hbmBanner;
    }

    const int CREDUIWIN_ENUMERATE_CURRENT_USER = 0x200, CRED_PACK_PROTECTED_CREDENTIALS = 0x1;
    const int ERROR_CANCELLED = 1223, ERROR_LOGON_FAILURE = 1326, ERROR_LOGON_TYPE_NOT_GRANTED = 1385;
    const int LOGON32_LOGON_INTERACTIVE = 2, LOGON32_LOGON_NETWORK = 3, LOGON32_PROVIDER_DEFAULT = 0;

    [DllImport("credui.dll", CharSet = CharSet.Unicode)]
    static extern int CredUIPromptForWindowsCredentials(ref CREDUI_INFO info, int authError, ref uint authPackage, IntPtr inAuthBuffer,
        uint inAuthBufferSize, out IntPtr outAuthBuffer, out uint outAuthBufferSize, ref bool save, int flags);

    [DllImport("credui.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CredUnPackAuthenticationBuffer(int flags, IntPtr authBuffer, uint authBufferSize, StringBuilder userName,
        ref int maxUserName, StringBuilder domainName, ref int maxDomainName, StringBuilder password, ref int maxPassword);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool LogonUser(string user, string? domain, string password, int logonType, int provider, out IntPtr token);

    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll")]
    static extern void RtlZeroMemory(IntPtr dest, UIntPtr size);

    /// Windows' credentials window with the current account filled in; true once its password is right.
    static bool AskPassword(Window owner, string reason)
    {
        int error = 0;
        for (int attempt = 0; attempt < 5; attempt++)
        {
            var info = new CREDUI_INFO
            {
                cbSize = Marshal.SizeOf<CREDUI_INFO>(),
                hwndParent = new WindowInteropHelper(owner).Handle,
                pszCaptionText = "Unlock Hidden",
                pszMessageText = "Enter your Windows password to " + reason + ".",
            };
            uint package = 0;
            bool save = false;
            int status = CredUIPromptForWindowsCredentials(ref info, error, ref package, IntPtr.Zero, 0, out var buffer, out uint size, ref save,
                                                           CREDUIWIN_ENUMERATE_CURRENT_USER);
            if (status == ERROR_CANCELLED) return false;
            if (status != 0)
            {
                ProblemLog.Note("The Windows password window couldn't be shown (" + status + "); Hidden opened without it");
                return true;
            }
            try
            {
                int userMax = 514, domainMax = 338, passwordMax = 514;
                var user = new StringBuilder(userMax);
                var domain = new StringBuilder(domainMax);
                var password = new StringBuilder(passwordMax);
                bool unpacked = CredUnPackAuthenticationBuffer(CRED_PACK_PROTECTED_CREDENTIALS, buffer, size, user, ref userMax, domain, ref domainMax, password, ref passwordMax);
                if (!unpacked)
                {
                    userMax = user.Capacity; domainMax = domain.Capacity; passwordMax = password.Capacity;
                    unpacked = CredUnPackAuthenticationBuffer(0, buffer, size, user, ref userMax, domain, ref domainMax, password, ref passwordMax);
                }
                if (!unpacked)
                {
                    ProblemLog.Note("The Windows password couldn't be read (" + Marshal.GetLastWin32Error() + ")");
                    error = ERROR_LOGON_FAILURE;
                    continue;
                }
                bool ok = IsCurrentUser(user.ToString(), domain.ToString(), password.ToString(), out error);
                password.Clear();
                if (ok) return true;
            }
            finally
            {
                RtlZeroMemory(buffer, (UIntPtr)size);
                Marshal.FreeCoTaskMem(buffer);
            }
            if (error == 0) error = ERROR_LOGON_FAILURE;
        }
        return false;
    }

    /// Whether the user name and password sign in to Windows as the account Clean Page runs under.
    static bool IsCurrentUser(string user, string domain, string password, out int error)
    {
        error = 0;
        if (domain.Length == 0 && user.IndexOf('\\') is int slash and > 0)    // "COMPUTER\name" or "MicrosoftAccount\name@..."
        {
            domain = user[..slash];
            user = user[(slash + 1)..];
        }
        string? d = domain.Length > 0 ? domain : null;
        if (!LogonUser(user, d, password, LOGON32_LOGON_INTERACTIVE, LOGON32_PROVIDER_DEFAULT, out var token))
        {
            error = Marshal.GetLastWin32Error();
            if (error != ERROR_LOGON_TYPE_NOT_GRANTED || !LogonUser(user, d, password, LOGON32_LOGON_NETWORK, LOGON32_PROVIDER_DEFAULT, out token))
            {
                if (error != ERROR_LOGON_FAILURE) ProblemLog.Note("The Windows password couldn't be checked (" + error + ")");
                return false;
            }
            error = 0;
        }
        try
        {
            using var signedIn = new WindowsIdentity(token);
            using var current = WindowsIdentity.GetCurrent();
            if (signedIn.User != null && signedIn.User == current.User) return true;
            error = ERROR_LOGON_FAILURE;      // another account's password
            return false;
        }
        finally { CloseHandle(token); }
    }
}
