# Ryzen 5 7520U AMD ACP6x PDM Microphone for macOS Sequoia

Sanitized **microphone-only** package for **AMD Ryzen 5 7520U** (Mendocino APU) Hackintosh on **macOS Sequoia, x86_64, OpenCore**.

Target microphone: built-in **digital MEMS / PDM microphone array** on **AMD ACP6x / ACP6.3**. This is separate from a Realtek analog codec, webcam microphone, USB mic, F4 hotkey, or mic-mute indicator.

No private serials, generated SMBIOS, OpenCore backups, EFI dumps, NVRAM data, or personal diagnostic output.

## What is included

- `ACPCapture.kext` — prebuilt x86_64 capture kext for AMD ACP6x `pci1022,15e2`; programs PDM DMA.
- `ACPMicPlugin.driver` — prebuilt input-only CoreAudio HAL plugin `AMD ACP PDM Microphone`, **48 kHz / 2 ch / float32**; software DC blocking, high-pass, AGC and gating.
- `ACPProbe.kext` — prebuilt read-only **stage 1** probe for `ACP_PIN_CONFIG`, `ACP_PGFSM_STATUS`, BAR0, power state; inject instead of `ACPCapture`, not alongside it.
- `src/capture` — `ACPCapture` source + `build.sh`.
- `src/plugin` — `ACPMicPlugin` source + `build.sh`.
- `src/probe` — `ACPProbe` source + `build.sh`; `./build.sh 1` builds stage 1.
- `src/regs` — register definitions.
- `src/tools` — upstream utilities, including `acpcap`; not required for the installer below.
- `install-acp-mic-sequoia.sh` — reversible OpenCore + HAL installer with backup + rollback.
- `LICENSE` — upstream MIT license, copyright Game-5040.

## Requirements

1. **macOS Sequoia**, x86_64; macOS 26 also supported upstream but this repo targets Sequoia.
2. **OpenCore kernel injection**; Lilu is not required.
3. OpenCore `Kernel > Add`, kext injection, and HAL installation permissions.
4. Actual hardware compatibility; **not every Ryzen 5 7520U board has routed PDM mic hardware**.
5. PCI ACP device `pci1022,15e2`.
6. `ACP_PIN_CONFIG` reads outside `{0,1,2,3,9,15}`. Outside this set indicates PDM-mode routing; it is necessary, not proof board pin routing / BIOS mic settings are correct.
7. No other microphone kext or HAL plugin claiming `pci1022,15e2`, including `ACPMicPlugin`, `AMDMicrophone*`, `ACPCapture*`, `ACPProbe`, or another ACP6x driver. Disable/remove `ACPProbe` before `ACPCapture`.
8. Keep `AppleALC.kext` if used; it does not replace this ACP6x PDM route. Realtek `ALC256` / `AppleALC` alone records silence on boards where mic is only on PDM.

## Hardware gate: read-only probe first

Back up `EFI/OC`, `config.plist`, `Kexts`, `/Library/Audio/Plug-Ins/HAL`, and verify rescue boot. Disable `ACPCapture`, `ACPMicPlugin`, `ACPProbe`, and conflicting ACP drivers in test setup.

Copy `ACPProbe.kext` to `EFI/OC/Kexts`, add one `Kernel > Add` entry, reboot, then run:

```sh
ioreg -rc ACPProbe -l | grep -E 'pinConfig|pgfsmStatus|barLen|pin_config'
```

Add:

```xml
<dict>
    <key>Arch</key><string>Any</string>
    <key>BundlePath</key><string>ACPProbe.kext</string>
    <key>Comment</key><string>ACP6x read-only probe</string>
    <key>Enabled</key><true/>
    <key>ExecutablePath</key><string>Contents/MacOS/ACPProbe</string>
    <key>MaxKernel</key><string></string>
    <key>MinKernel</key><string>24.0.0</string>
    <key>PlistPath</key><string>Contents/Info.plist</string>
</dict>
```

Validate `config.plist`. Check `ACP_PIN_CONFIG`. If it reads `0`, `1`, `2`, `3`, `9`, `15`, `0xDEADBEEF`, or cannot be read, **stop**: simple PDM route may not be enabled on this board. Check BIOS microphone settings or board-specific Linux quirks. Do not inject `ACPCapture` blindly.

On Sequoia use `MinKernel=24.0.0`, not upstream `MinKernel=25.0.0`; `MaxKernel` remains empty.

## Install capture + CoreAudio

Only after `ACP_PIN_CONFIG` passes hardware gate, remove/disable `ACPProbe`, then run with administrator privileges:

```sh
sudo bash install-acp-mic-sequoia.sh
```

The script:

1. Creates `backups/acp-mic-*` with `config.plist`, existing `ACPCapture.kext`, `ACPProbe.kext`, `ACPMicPlugin.driver`.
2. Removes `ACPProbe.kext`, replaces `ACPCapture.kext`.
3. Removes any enabled `ACPProbe` / `ACPCapture` `Kernel Add` entries.
4. Adds enabled `ACPCapture.kext`, `MinKernel=24.0.0`, `Contents/MacOS/ACPCapture`, `Contents/Info.plist`.
5. Installs + ad-hoc signs `ACPMicPlugin.driver` in `/Library/Audio/Plug-Ins/HAL`, sets `root:wheel`, permissions, clears quarantine.
6. Restarts `coreaudiod`.
7. Validates OpenCore `config.plist`; rolls back automatically on installer error.

Default OpenCore volume is `/Volumes/SYSTEM`; override:

```sh
sudo ESP=/Volumes/EFI bash install-acp-mic-sequoia.sh
```

After installing, **fully reboot**, open **System Settings → Sound → Input**, select **AMD ACP PDM Microphone**, grant microphone permission per app. Device is **2-channel 48 kHz float32**. Speech should produce level movement if `writeBytes` increases but audio is silent, check `ACP_PIN_CONFIG`, power state, PDM pin routing/BIOS, selected input, app permissions, other audio apps, `ACPCapture`, then `ACPMicPlugin`.

Checks:

```sh
kmutil showloaded | grep ACPCapture
ioreg -rc ACPCapture -w0 | grep -E 'writeBytes|dmaEnable|ticks'
ioreg -rc ACPCapture -l | head -50
system_profiler SPAudioDataType | grep -A6 'AMD ACP PDM'
log show --last 5m --predicate 'eventMessage CONTAINS "ACPMic"' --style compact
```

`tools/acpcap`, when built, can also capture 5 seconds:

```sh
./acpcap 5 /tmp/test.wav
```

Test Voice Memos, QuickTime, FaceTime, browser, Zoom, etc. after granting app mic permission. FaceTime uses microphone permission separately from camera. Webcam setup is separate.

## Build from source

Requires Xcode Command Line Tools + `clang`, no DriverKit entitlement.

```sh
cd src/capture && ./build.sh
cd ../plugin && ./build.sh
cd ../probe && ./build.sh 1
```

Build outputs are generated inside `src/capture`, `src/plugin`, `src/probe`; prebuilt copies are already included at repo root. Do not inject `ACPProbe` + `ACPCapture` at once. Built artifacts may need re-copy into test EFI + reboot.

## Rollback / uninstall

Rollback to backup created by installer:

```sh
sudo bash install-acp-mic-sequoia.sh restore backups/acp-mic-TIMESTAMP
```

or explicitly:

```sh
sudo bash install-acp-mic-sequoia.sh restore /full/path/to/backups/acp-mic-TIMESTAMP
```

Manual uninstall:

```sh
sudo rm -rf /Library/Audio/Plug-Ins/HAL/ACPMicPlugin.driver
sudo launchctl kickstart -k system/com.apple.audio.coreaudiod
```

Disable/remove `ACPCapture.kext`, `ACPProbe.kext`, `ACPMicPlugin.driver`, restore original `config.plist`, remove test kexts, reboot. Reboot from rescue + restore full `OC` backup if anything fails. **Do not test multiple conflicting ACP drivers at once.**

## Known limitations

- **No F4 hotkey, mic-mute key handling, hardware mic LED, or `AMD Micro PEP` port.** Separate Windows `AMD Micro PEP` power-management driver is not this microphone path.
- No hardware AEC, beamforming, noise suppression, F4 mic toggle, LED control. Software gating/AGC/high-pass only.
- No webcam. Use separate webcam USB mapping + UVC checks.
- Only one PDM instance; 48 kHz fixed decimation; stereo treated as two capsules.
- Sleep/wake may require re-opening device (`StopIO`/`StartIO` re-arms; re-open after wake).
- Ad-hoc signing for HAL; kext injection policy remains user's responsibility.
- **Build checks performed for this repo do not prove silent audio is fixed on Ryzen 5 7520U**; actual mic capture on your board must be tested.

## Credits / upstream

Based on MIT-licensed [Game-5040/acp6x-pdm-macos](https://github.com/Game-5040/acp6x-pdm-macos), sanitized for **Ryzen 5 7520U** + macOS Sequoia. Upstream testing is on other AMD ACP6x Ryzen laptops; upstream credits Linux `snd_pci_acp6x`, `dmic-codec`, `acp6x-omen-dkms`, `ps-pdm-dma`, LatSOFAudio, CmlSOFAudio, related HAL/kext examples.

## Contributors

- `renelety3`
- `OpenCode`

See [`CONTRIBUTORS.md`](CONTRIBUTORS.md).
