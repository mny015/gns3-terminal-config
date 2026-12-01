# GNS3 + Kitty

> One terminal window. Multiple device consoles. No manual launcher setup.

A Linux installer that integrates Kitty with the GNS3 desktop application, opening each Telnet console in a separate, named tab in a dedicated Kitty instance.

[Installation](#installation) · [How it works](#how-it-works) · [Troubleshooting](#troubleshooting) · [Rollback](#rollback)

## Installation

**Requirements:** Linux, GNS3 desktop, Bash, Kitty, Telnet, `flock`, `timeout`, and Python 3. The installer offers to install missing dependencies on apt, pacman, and dnf systems. GNS3 itself must already be installed.

1. Start GNS3 at least once to initialize its settings, then close it completely.
2. Open a terminal in the directory containing `install.sh`.
3. Run the installer as your normal desktop user:

   ```bash
   bash install.sh
   ```

4. Confirm the configuration update when prompted. If multiple GNS3 versions or profiles exist, select your active configuration.
5. Reopen GNS3, start your lab devices, and open their consoles.

- [x] No hard-coded username
- [x] Dedicated Kitty instance and local Unix socket
- [x] Node names as tab titles
- [x] Locking for simultaneous console launches
- [x] Backups before replacing existing launcher or GNS3 settings
- [x] Existing Kitty configuration preserved

## How it works

```mermaid
flowchart TD
    A[GNS3 opens a console] --> B[Console launcher]
    B --> C{Dedicated Kitty running?}
    C -->|Yes| D[Open a named tab]
    C -->|No| E[Start dedicated Kitty window]
    D --> F[Telnet device console]
    E --> F
```

The installer writes `~/.local/bin/gns3-kitty-console` and creates `gns3.conf` in the Kitty configuration directory (normally `~/.config/kitty`). It uses Python's JSON support to update only the `MainWindow.telnet_console_command` setting in the selected GNS3 GUI configuration file.

## Troubleshooting

<details>
<summary><b>GNS3 settings were not detected or updated</b></summary>

Run GNS3 once, close it, and rerun the installer. You can also specify a configuration file directly:

```bash
bash install.sh --config "$HOME/.config/GNS3/2.2/gns3_gui.conf"
```

Use the path appropriate for your installed version/profile. Alternatively, go to **Edit → Preferences → General → Console applications** and paste the command printed by the installer into the Telnet console command field.

</details>

<details>
<summary><b>Kitty does not start</b></summary>

Check the startup log:

```bash
cat "${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}}/gns3-kitty/console.log"
```

Make sure Kitty is installed and works from your graphical desktop. Close the dedicated Kitty window before changing its configuration and testing again.

</details>

<details>
<summary><b>How do I change the tab appearance?</b></summary>

Edit `gns3.conf` in your Kitty configuration directory. For a simple appearance, for example:

```conf
tab_bar_style powerline
tab_bar_min_tabs 1
```

The launcher forces socket-only remote control for the dedicated instance, without modifying your main Kitty configuration.

</details>

## Rollback

Close GNS3 and the dedicated Kitty window. Restore the previous console command using GNS3 preferences, or restore the GNS3 configuration backup printed during installation. Then remove `~/.local/bin/gns3-kitty-console` if you no longer need it (or restore its backup). Remove `gns3.conf` only if the installer created it and you no longer need it. Dependencies are not removed automatically.

## Notes

- Intended for the native Linux GNS3 desktop app, not the web client or a sandboxed installation.
- Telnet is unencrypted; use it for trusted lab consoles only.
- The installer has a manual fallback when it cannot safely identify or update the GUI configuration.
- For reference: [GNS3 console documentation](https://docs.gns3.com/docs/using-gns3/beginners/the-console-terminal) and [Kitty remote control documentation](https://sw.kovidgoyal.net/kitty/remote-control/).
