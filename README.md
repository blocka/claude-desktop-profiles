# claude-desktop-profiles

Run Claude Desktop on macOS with more than one account at the same time.

`make-profile.sh` creates a small launcher app, `~/Applications/Claude (<name>).app`.
It starts Claude Desktop with its own `--user-data-dir`, so that copy keeps its
own login, settings, MCP servers and extensions. Your normal Claude app is not
changed.

Based on the idea in
[Adam-Zaghloul/claude-desktop-switcher](https://github.com/Adam-Zaghloul/claude-desktop-switcher)
(Linux), adapted for macOS.

## Install

```bash
git clone https://github.com/blocka/claude-desktop-profiles.git
cd claude-desktop-profiles
./make-profile.sh work
```

Drag `~/Applications/Claude (work).app` to the Dock. Make one launcher per account.

## Signing in (important)

Sign-in finishes with a `claude://` link. macOS sends that link to the copy of
Claude that started first, not to the one you are signing in.

1. Quit every other copy of Claude (Cmd+Q).
2. Open the launcher and sign in.
3. Open your other Claude copies again.

You do this only once per profile. Each profile remembers its login.

## How it works

- Clicking the launcher when its profile is not running starts
  `open -n -a Claude --args --user-data-dir=~/Library/Application Support/Claude-accounts/<name>`.
- Clicking it when that profile is already running brings its window to the
  front. Two copies on one profile can corrupt it. The first time, macOS asks
  to let the launcher control "System Events". Click Allow.
- When a launcher profile is running, opening Claude.app from Applications or
  Spotlight brings that window forward. Use your normal Claude's own Dock icon.

## Remove a profile

```bash
rm -rf "$HOME/Applications/Claude (work).app"
rm -rf "$HOME/Library/Application Support/Claude-accounts/work"
```

## Caveats

- Not supported by Anthropic. A Claude update could stop `--user-data-dir`
  from working.
- Every launcher uses the Claude icon. Tell them apart by name.
- Tested with Claude Desktop 6.28899.6 on macOS 26.

## License

MIT
