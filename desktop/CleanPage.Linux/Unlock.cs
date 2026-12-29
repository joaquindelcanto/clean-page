using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using Gtk;

namespace CleanPage.Linux;

/// Checks the password of the person signed in to this computer, through PAM (Dec 29, 2026; the owner's request:
/// "Ubuntu users have a general password for their account. Is it possible to use a prompt for that same password?").
/// Used to open the Hidden section. Runs the "login" service's checks for the current user; pam_unix checks the
/// password through its helper unix_chkpwd, so this works without special rights. The password is never kept,
/// written down or logged: it lives only for the length of one check.
public static unsafe class Pam
{
    public enum Result { Correct, Wrong, Unavailable }

    const string Lib = "libpam.so.0";
    const int PAM_SUCCESS = 0, PAM_CONV_ERR = 19;
    const int PAM_PROMPT_ECHO_OFF = 1, PAM_PROMPT_ECHO_ON = 2, PAM_ERROR_MSG = 3, PAM_TEXT_INFO = 4;
    const int PAM_AUTH_ERR = 7, PAM_MAXTRIES = 11;

    [StructLayout(LayoutKind.Sequential)] struct PamMessage { public int Style; public IntPtr Text; }
    [StructLayout(LayoutKind.Sequential)] struct PamResponse { public IntPtr Resp; public int RetCode; }
    [StructLayout(LayoutKind.Sequential)] struct PamConv { public IntPtr Conv; public IntPtr AppData; }

    [DllImport(Lib)] static extern int pam_start(string service, string user, PamConv* conv, out IntPtr handle);
    [DllImport(Lib)] static extern int pam_authenticate(IntPtr handle, int flags);
    [DllImport(Lib)] static extern int pam_end(IntPtr handle, int status);

    sealed class Answers { public byte[] Password = Array.Empty<byte>(); public byte[] User = Array.Empty<byte>(); }

    /// The current user's name as the system knows it.
    public static string UserName => Environment.UserName;

    /// Checks `password` for the current user. Slow (PAM waits a few seconds after a wrong password), so call it off
    /// the UI thread.
    public static Result Check(string password)
    {
        var answers = new Answers { Password = Encoding.UTF8.GetBytes(password), User = Encoding.UTF8.GetBytes(UserName) };
        var handle = GCHandle.Alloc(answers);
        var conv = (PamConv*)NativeMemory.AllocZeroed((nuint)sizeof(PamConv));
        try
        {
            conv->Conv = (IntPtr)(delegate* unmanaged[Cdecl]<int, PamMessage**, PamResponse**, IntPtr, int>)&Converse;
            conv->AppData = GCHandle.ToIntPtr(handle);
            IntPtr pamh;
            try
            {
                if (pam_start("login", UserName, conv, out pamh) != PAM_SUCCESS || pamh == IntPtr.Zero) return Result.Unavailable;
            }
            catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException) { return Result.Unavailable; }
            int status = pam_authenticate(pamh, 0);
            pam_end(pamh, status);
            if (status == PAM_SUCCESS) return Result.Correct;
            if (status != PAM_AUTH_ERR && status != PAM_MAXTRIES) ProblemLog.Note("The account password couldn't be checked (PAM " + status + ")");
            return Result.Wrong;
        }
        finally
        {
            Array.Clear(answers.Password);
            handle.Free();
            NativeMemory.Free(conv);
        }
    }

    /// PAM's questions: the password for prompts that hide what is typed, the user name for any other prompt.
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    static int Converse(int count, PamMessage** messages, PamResponse** responses, IntPtr appData)
    {
        if (count <= 0 || count > 32 || messages == null || responses == null) return PAM_CONV_ERR;
        if (GCHandle.FromIntPtr(appData).Target is not Answers answers) return PAM_CONV_ERR;
        // PAM frees the answers with free(), so they are made with malloc (NativeMemory)
        var list = (PamResponse*)NativeMemory.AllocZeroed((nuint)count, (nuint)sizeof(PamResponse));
        for (int i = 0; i < count; i++)
        {
            switch (messages[i]->Style)
            {
                case PAM_PROMPT_ECHO_OFF: list[i].Resp = CString(answers.Password); break;
                case PAM_PROMPT_ECHO_ON: list[i].Resp = CString(answers.User); break;
                case PAM_ERROR_MSG: case PAM_TEXT_INFO: break;
                default:
                    for (int j = 0; j < i; j++) Wipe(list[j].Resp);
                    NativeMemory.Free(list);
                    return PAM_CONV_ERR;
            }
        }
        *responses = list;
        return PAM_SUCCESS;
    }

    static IntPtr CString(byte[] bytes)
    {
        var p = (byte*)NativeMemory.Alloc((nuint)bytes.Length + 1);
        bytes.AsSpan().CopyTo(new Span<byte>(p, bytes.Length));
        p[bytes.Length] = 0;
        return (IntPtr)p;
    }

    static void Wipe(IntPtr p)
    {
        if (p == IntPtr.Zero) return;
        var b = (byte*)p;
        for (int i = 0; b[i] != 0; i++) b[i] = 0;
        NativeMemory.Free(b);
    }
}

/// The password window that opens Hidden: "Enter the password you use to sign in to this computer."
public static class UnlockDialog
{
    /// Asks for the account password and checks it; calls `done` on the UI thread with true if it was right. If PAM
    /// can't be used at all on this system, Hidden opens without asking (as Photos does on a phone with no passcode).
    public static void Ask(Window parent, string reason, Action<bool> done, string? problem = null)
    {
        var dialog = Adw.AlertDialog.New("Unlock Hidden", (problem != null ? problem + "\n\n" : "") +
            $"Enter the password you use to sign in to this computer to {reason}.");
        var entry = PasswordEntry.New();
        entry.SetShowPeekIcon(true);
        entry.SetProperty("activates-default", new GObject.Value(true));
        entry.SetProperty("placeholder-text", new GObject.Value("Password for " + Pam.UserName));
        dialog.SetExtraChild(entry);
        dialog.AddResponse("cancel", "Cancel");
        dialog.AddResponse("unlock", "Unlock");
        dialog.SetResponseAppearance("unlock", Adw.ResponseAppearance.Suggested);
        dialog.SetDefaultResponse("unlock");
        dialog.SetCloseResponse("cancel");
        var sync = SynchronizationContext.Current;
        dialog.OnResponse += (_, a) =>
        {
            string password = entry.GetText();
            entry.SetText("");
            if (a.Response != "unlock") { done(false); return; }
            if (password.Length == 0) { Ask(parent, reason, done, "Type your password, then click Unlock."); return; }
            Task.Run(() =>
            {
                var result = Pam.Check(password);
                void Finish()
                {
                    switch (result)
                    {
                        case Pam.Result.Correct: done(true); break;
                        case Pam.Result.Unavailable:
                            ProblemLog.Note("The account password can't be checked on this computer; Hidden opened without it");
                            done(true);
                            break;
                        default: Ask(parent, reason, done, "That password isn't right. Try again."); break;
                    }
                }
                if (sync != null) sync.Post(_ => Finish(), null); else Finish();
            });
        };
        dialog.Present(parent);
        entry.GrabFocus();
    }
}
