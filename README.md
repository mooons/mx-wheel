# MX Wheel

Reverse the scroll wheel on external mice while keeping natural scrolling on your Mac’s trackpad. MX Wheel configures each compatible mouse when you log in or connect it, then exits.

> [!NOTE]
> MX Wheel was developed using **GPT 6.3 Astra**.

It uses macOS IOKit settings directly. It doesn’t open an input device, monitor keystrokes, intercept events, or need Accessibility or Input Monitoring permission. There’s no menu bar app. On macOS 27.3 this avoids the persistent “Accessing keyboard and mouse” indicator for wheel inversion. Other apps’ privacy indicators are unaffected.

[Install](#install) · [Verify](#verify) · [Update](#update) · [Uninstall](#uninstall) · [Troubleshooting](#troubleshooting)

## What changes

| Setting | Behavior |
| --- | --- |
| Wheel direction | Reversed relative to the macOS Natural scrolling setting. The curve applies to **all scroll axes** on the mouse. |
| Wheel speed | Linear scrolling at about **three lines per reported vertical wheel unit**. A fast spin can send multiple units in one report. |
| Pointer acceleration | Disabled on compatible mice. If you prefer accelerated pointer movement, take this into account before installing. |
| Trackpad and global settings | Left unchanged. Keep Natural scrolling on if you want natural trackpad gestures and conventional mouse scrolling. |

MX Wheel has no brand restriction. It looks for the standard macOS mouse scroll driver and a mouse collection, including mice behind composite USB receivers. It skips built-in devices, trackpads, touchpad collections, existing custom curves, and drivers that lack usable scroll calibration.

**Compatibility.** Physical testing on macOS 27.3 covered one external mouse. Single steps measured about three lines in an AppKit test window. The test suite simulates additional wheel resolutions, Bluetooth mice, and USB receivers. High-resolution wheels may report several units per notch. Vendor drivers and future macOS versions can change how the curve behaves.

## Install

You need a Mac logged in to a desktop session and Apple’s Command Line Tools or Xcode. The source uses APIs introduced in macOS 12. Compatibility with earlier releases than 27.3 is unverified.

1. Quit any other scrolling utility and turn off its automatic startup if it would reverse the wheel again. MX Wheel leaves those apps and their permissions alone.
2. From GitHub, select **Code → Download ZIP** and extract the archive, or clone the repository using **Code → HTTPS**.
3. Open Terminal in the extracted or cloned folder containing `install.sh`. Type `cd` followed by a space, drag the folder into Terminal, and press Return.
4. Run the installer as your regular user, without `sudo`.

   ```sh
   ./install.sh
   ```

If the developer tools are missing, run `xcode-select --install`, finish Apple’s installation, then rerun `./install.sh`. If an archive lost its executable bits, use `/bin/bash ./install.sh`.

The [installer](install.sh) compiles the source locally, generates a LaunchAgent for your home directory, and loads it immediately. There’s no package manager, background server, or separate app to launch. You can remove the downloaded source after installation.

## Verify

With the mouse connected, wait a few seconds and run this from any folder.

```sh
"$HOME/Library/Application Support/MX Wheel/mx-wheel" status
```

The following example uses fictional device names and settings.

```text
Example Mouse: inverted, 3 lines per wheel unit, gain -163840, pointer acceleration -1
Example Trackpad: skipped (trackpad)
```

The gain varies by device. A pointer acceleration value of `-1` means disabled. Try the wheel and trackpad in the same window. They should scroll in opposite directions for the same physical movement.

For a one-time reapplication, use the installed helper.

```sh
"$HOME/Library/Application Support/MX Wheel/mx-wheel" apply
```

## Update

Download the new version or pull the latest changes in your clone, then run `./install.sh` again. The installer builds before replacing the existing job, preserves connection records, and attempts to restore the previous installation if loading the update fails.

## Uninstall

Run **one** of these commands. The installed uninstaller works even after you delete the checkout.

```sh
"$HOME/Library/Application Support/MX Wheel/uninstall.sh"
```

Or, from the project directory, run the following.

```sh
./uninstall.sh
```

The [uninstaller](uninstall.sh) unloads the job, resets the curves MX Wheel applied to connected mice, and restores saved pointer values where they still match the helper’s settings. It preserves a replacement curve or pointer setting from another utility. Disconnected mice lose these per-connection overrides automatically.

It removes the LaunchAgent and managed files, leaving unrelated files alone. If a reset fails, the helper and restore data stay in place. Reconnect the affected mouse and rerun the uninstaller. You can then re-enable any scrolling utility you disabled before installation.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| No mouse scroll services connected | Connect or wake the mouse and run `status` again. Installing with no mouse attached is fine. |
| Skipped device | Read the reason in `status`. A custom driver or existing curve can take precedence. If you disable another scrolling utility, reconnect the mouse before retrying. |
| Wrong direction or speed | Check for a second inversion utility, the global Natural scrolling setting, and high-resolution wheel mode. Try the mouse’s standard wheel mode. |
| Settings disappear after reconnecting | Run `apply` and check the job below. If the job is missing, rerun the installer from the source folder. |
| Missing receipt or conflicting LaunchAgent | The scripts protect existing manual installations and modified jobs. Check the paths below and use the previous installation’s own removal procedure before installing. |
| Privacy indicator still visible | Expand the indicator to identify the active app. MX Wheel does not turn off system-wide privacy reporting. |

To inspect the job, run the following.

```sh
launchctl print "gui/$(id -u)/local.mx-wheel"
```

After a successful run, `state = not running` and `last exit code = 0` are expected. The job waits for macOS to announce another mouse scroll service. The helper’s `status`, `apply`, and `reset` commands return `0` for a completed scan (including skipped devices), `1` for an error, and `2` when no mouse scroll service is present.

## Installed files and privacy

| Location | Purpose |
| --- | --- |
| `~/Library/LaunchAgents/local.mx-wheel.plist` | Runs at login and when macOS publishes a mouse scroll service. |
| `~/Library/Application Support/MX Wheel/` | Contains the compiled helper, uninstaller, shared shell functions, and an installation receipt. |
| `~/Library/Application Support/MX Wheel/connections.plist` | Stores the applied gain and any pointer value replaced, keyed by boot and service ID. Created as needed. |

The helper makes no network requests or firmware changes. It reads device properties locally and prints product names in terminal output. It stores no input events, device names, or serial numbers. Before sharing diagnostics, redact device names and home paths. Keep the generated LaunchAgent, installation receipt, and `connections.plist` private.

## Build and test

```sh
make
./build/mx-wheel status
make test
```

`make` builds locally without installing. The build directory and installed copy have separate restore records. Use the installed executable for changes. The tests simulate device properties, rollback and conflicts, and exercise the shell scripts with a temporary home, a stub helper, and a simulated launch service. They do not change real mouse settings or login items. One test deliberately rejects a simulated write to check rollback. The resulting warning is expected.

The [helper](src/mx-wheel.m) derives a signed 16.16 linear gain from vertical scroll resolution and report rate. The default rate is 67 Hz. For example, a resolution of 8 at the default rate gives a gain of −163840. See Apple’s [scroll filter](https://github.com/apple-oss-distributions/IOHIDFamily/blob/main/IOHIDEventSystemPlugIns/IOHIDPointerScrollFilter.cpp), [accelerator](https://github.com/apple-oss-distributions/IOHIDFamily/blob/main/IOHIDEventSystemPlugIns/IOHIDAcceleration.cpp), and [parametric algorithm](https://github.com/apple-oss-distributions/IOHIDFamily/blob/main/IOHIDEventSystemPlugIns/IOHIDAccelerationAlgorithm.cpp) for the underlying calculation.

## License

[MIT](LICENSE)
