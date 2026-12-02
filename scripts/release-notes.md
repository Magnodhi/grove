## Install

**Homebrew (macOS, recommended)** installs grove into Applications and the `grove` command onto your PATH, and `brew upgrade` keeps it current:

```sh
brew install --cask magnodhi/tap/grove
```

**DMG (macOS)**

1. Download **grove-{{VERSION}}.dmg** below and open it.
2. Drag **grove** into **Applications**. If you're upgrading, quit grove first and replace the old copy.

   To check the download is the one published here, run `shasum -a 256 ~/Downloads/grove-{{VERSION}}.dmg` in Terminal. It should print `{{SHA256}}`.
3. Open grove from Applications. macOS will say it can't verify the app: click **Done**.
4. Open **System Settings → Privacy & Security**, scroll to the message about grove and click **Open Anyway**, then confirm.

You need to do step 4 again after each upgrade. For the `grove` command in your terminal:

```sh
ln -sf /Applications/grove.app/Contents/MacOS/grove ~/.local/bin/grove
```

**Linux:** download `grove_{{VERSION}}_linux_<arch>.tar.gz` below and put `grove` on your PATH. Needs WebKitGTK 4.1.

Requires macOS 13 or later, on Intel or Apple silicon.
