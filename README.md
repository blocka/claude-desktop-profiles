# claude-desktop-profiles

Run Claude Desktop on macOS or Windows with more than one account at the same time.

Each profile launcher starts Claude Desktop with its own `--user-data-dir`,
so each account keeps separate login, settings, MCP servers and extensions.
The normal Claude app is not changed.

Based on the idea in
[Adam-Zaghloul/claude-desktop-switcher](https://github.com/Adam-Zaghloul/claude-desktop-switcher)
(Linux), adapted for macOS.

## macOS install

```bash
git clone https://github.com/blocka/claude-desktop-profiles.git
cd claude-desktop-profiles
./make-profile.sh work
```

Drag `~/Applications/Claude (work).app` to the Dock. Make one launcher per account.

## Windows 10/11 install

Create one profile for each Claude account:

```powershell
git clone https://github.com/blocka/claude-desktop-profiles.git
cd claude-desktop-profiles
.\make-profile.ps1 work
```

This creates `Claude (work).lnk` under:

```text
%APPDATA%\Microsoft\Windows\Start Menu\Programs\Claude Profiles
```

Open that shortcut to start the profile. Profile data is stored at:

```text
%APPDATA%\Claude-accounts\work
```

The shortcut targets Claude directly with `--user-data-dir` and uses Claude's
original icon. Make as many profiles as needed:

```powershell
.\make-profile.ps1 work
.\make-profile.ps1 personal
```

### Windows sign-in

The browser sign-in flow uses a global `claude://` callback. To route that callback to a Claude profile instead of the normal app, install
the one-running-profile handler:

```powershell
.\configure-claude-url-handler.ps1 -Install
```

The handler scripts are copied to `%APPDATA%\Claude-accounts`. The installer
replaces the per-user `HKCU\Software\Classes\claude\shell\open\command`
registration. Claude Store app activation is also handled by a monitor in the
same profile directory. Reversible protocol state is stored in
`%APPDATA%\Claude-accounts\claude-url-handler-state.json`.

The monitor is temporary. It is started only when `-Install` is run and is not
registered under Windows startup keys. It must be stopped after profile sign-in.

To sign in:

1. Close every other Claude process.
2. Open only one profile shortcut, such as `Claude (work).lnk`.
3. Sign in in that app.
4. When the browser asks to open Claude, Windows routes the callback to that profile.
5. Run `.\configure-claude-url-handler.ps1 -Remove` to stop the temporary monitor and restore the original callback handler.

Do not start two profile copies when signing in. Only one profile may run for
callback routing to be unambiguous.

When creating another profile later, run `-Install` again, open and sign in to
that profile, then run `-Remove` again. The monitor does not run after Windows
starts and is not needed outside profile setup.

Remove the callback registration and restore the value that existed before installation:

```powershell
.\configure-claude-url-handler.ps1 -Remove
```

This removes the handler and monitor and restores the saved Windows protocol command.

## Remove a profile

macOS:

```bash
rm -rf "$HOME/Applications/Claude (work).app"
rm -rf "$HOME/Library/Application Support/Claude-accounts/work"
```

Windows:

```powershell
.\remove-profile.ps1 work
```

This removes the `Claude (work)` Start Menu shortcut and
`%APPDATA%\Claude-accounts\work`.

## Caveats

- Not supported by Anthropic. A Claude update could stop `--user-data-dir`
  from working.
- Every launcher uses the Claude icon. Tell them apart by name.
- Tested with Claude Desktop 6.28899.6 on macOS 26.
- Tested with Claude Desktop 6.28899.6 from the Microsoft Store on Windows.

## License

MIT
