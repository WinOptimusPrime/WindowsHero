<div align="center">

# WindowsHero

**Single-file Windows 10/11 gaming optimizer, bufferbloat tester, and BIOS/RAM checker.**

[![Version](https://img.shields.io/badge/v1.1.1-6366F1?style=flat-square)](https://github.com/WinOptimusPrime/WindowsHero/releases/latest)
[![OS](https://img.shields.io/badge/Windows_10%2F11_%26_LTSC-18181B?style=flat-square&logo=windows11&logoColor=white)](#compatibility--safety)
[![Anti-Cheat](https://img.shields.io/badge/VAC_%7C_FACEIT_%7C_Vanguard_%7C_EAC-Safe-10B981?style=flat-square)](#compatibility--safety)
[![License](https://img.shields.io/badge/MIT-27272A?style=flat-square)](LICENSE)

[Website](https://winoptimusprime.github.io/WindowsHero/) &middot; [Source (`WindowsHero.ps1`)](WindowsHero.ps1) &middot; [How to run](#how-to-run) &middot; [What it does](#whats-inside) &middot; [FAQ](#quick-faq)

<br/>

![WindowsHero Dark Mode and Apple Silver Light Mode split interface](./assets/windowshero-split.png)

*Automatically follows your Windows theme — Dark Mode or Apple-style Silver Light Mode.*

</div>

---

## How to run

No installer, no `.exe`, and no background tray app.

1. Press **Win + X** and open **Terminal (Admin)** (or PowerShell as Administrator).
2. Paste this command and press **Enter**:

```powershell
irm https://raw.githubusercontent.com/WinOptimusPrime/WindowsHero/main/WindowsHero.ps1 | iex
```

3. Click **1-Click Optimize Windows 11** on the right (or click **Customize** first if you want to uncheck anything).

> **Prefer a pinned release with SHA-256 verification?** Download `WindowsHero.ps1` and `SHA256SUMS.txt` from [Releases](https://github.com/WinOptimusPrime/WindowsHero/releases/latest):
> ```powershell
> $v = 'v1.1.1'
> iwr "https://github.com/WinOptimusPrime/WindowsHero/releases/download/$v/WindowsHero.ps1" -OutFile WindowsHero.ps1
> iwr "https://github.com/WinOptimusPrime/WindowsHero/releases/download/$v/SHA256SUMS.txt" -OutFile SHA256SUMS.txt
> (Get-FileHash .\WindowsHero.ps1 -Algorithm SHA256).Hash -eq ((Get-Content .\SHA256SUMS.txt).Split()[0])
> powershell -ExecutionPolicy Bypass -File .\WindowsHero.ps1
> ```

> Before changing a single setting, WindowsHero creates a Windows Restore Point and locks your original settings snapshot in an **admin-only directory** (`C:\Program Files\WindowsHero\backups\baseline_backup.json`). Click **Restore All** anytime to revert every modified Windows setting, policy, power plan, service, scheduled task, Defender exclusion, network config, shortcut, and GPU clock. *(Note: optional Microsoft Store bloat apps removed by Safe Debloat are not automatically reinstalled and can be reinstalled anytime from Microsoft Store or `winget`.)*

---

## What's inside

### 1. System & Games
- **CPU & Power:** Sets native Balanced + Win11 Best Performance overlay, tunes Intel Hybrid Thread Director (`HeteroPolicy` / `SchedPolicy`), checks `amd3dvcacheSvc` on dual-CCD X3D CPUs, and disables NVMe / PCIe ASPM / USB idle sleep.
- **Input & Display:** 1:1 raw mouse (Pointer Precision off, 6/11 live), StickyKeys off, locks your monitor to its max refresh rate, keeps MPO ON, enables HAGS + DirectX Flip-Model + VRR.
- **Multi-Game Support:** Auto-detects CS2, Valorant, Apex Legends, Fortnite, Overwatch 2, Call of Duty, Rainbow Six Siege, Marvel Rivals, and PUBG from launcher manifests. Sets High-Perf GPU and High DPI override per game. For CS2, optionally applies a clean video/launch config (with its own **Restore CS2 / FPS Video Config** undo button) and Core-0-free Steam/CS2 shortcuts on 8C/16T+ CPUs.
- **Windows Cleanup & Penalty Software:** Applies 115+ telemetry/AI/Recall/Edge background policies, disables per-user Chrome/`GoogleUpdater` background auto-update tasks (manual updates stay intact), removes 29 consumer bloat apps (keeps Store, Xbox, OneDrive, and Photos), trims 40+ safe services and 75 periodic tasks, and flags installed FPS-draining apps (RGB suites, overlays, sensor pollers) without auto-uninstalling anything.
- **Targeted Defender Exclusions (Optional in Customize):** Keeps Windows Defender Real-Time Protection **100% ON** while adding verified full-path exclusions for detected game install folders, the exact full path to `cs2.exe` (never a bare process name), and `C:\Program Files\FACEIT AC` when installed. All exclusions added by WindowsHero are tracked in admin-only storage and removed on **Restore All**.
- **Native GPU Auto-OC (No Afterburner needed):** Uses signed driver APIs (`nvml.dll` on NVIDIA, isolated `amdadlx64.dll` / Adrenalin XML on AMD Radeon) to apply a conservative stock-voltage boost and exit immediately — 0% background polling overhead. Persistent boot/logon scripts are stored in **admin-only** `C:\Program Files\WindowsHero\` with explicit `SYSTEM`/`Administrators`-only write ACLs.
- **Match-Day Utilities:** One-click buttons to launch Steam without Core 0, run Match Mode (closes browsers/pollers and trims idle RAM), purge all DirectX/GPU/game shader caches, or restore only your CS2/FPS video config.

### 2. Network & Bufferbloat Lab
- **Live Bufferbloat Test:** Measures Unloaded, Download, and Upload latency with 90th-percentile throughput sparklines, shared-scale latency box-plots, one-way UDP jitter, packet delivery %, and an `A+` to `F` grade.
- **Game Server Route Map:** Pings live Valve CS2, FACEIT, and Riot Valorant relays worldwide and plots your route on a zoomable regional map.
- **1-Click Ethernet Tuning:** Vendor-agnostic NIC tweaks (Realtek, Intel, Killer, Marvell, Broadcom — Interrupt Moderation/EEE/LSO/RSC/ms_pacer off, TX/RX=512, MSI-X High IRQ), UDP URO/USO off, safe Win11 `BBRv2` (with 6 loopback tests and automatic CUBIC rollback), and optional 1.0 Gbps Full Duplex pacing on 2.5GbE+ NICs.

### 3. BIOS & RAM Optimizer
- **Zero Kernel Drivers:** Reads your motherboard, BIOS date, live CPU boost, Resizable BAR, RAM speed, channel mode, rank, voltage, and RAM part-number IC die via standard Windows SMBIOS/WMI — never loads `WinRing0`.
- **Board-Specific Guide:** Detects whether you are on AMD AM5, AMD AM4, or Intel, plus your motherboard brand (ASUS, MSI, Gigabyte, ASRock), and gives exact menu paths and target values for EXPO/XMP, secondary RAM timings (`tREFI`, `tRFC`, `tRRDS/L`, `tFAW`), and PBO / Boost tuning.

---

## Compatibility & safety

- **OS:** Windows 11 (Home, Pro, Enterprise, **24H2 IoT Enterprise LTSC**) and Windows 10 22H2/LTSC.
- **Anti-Cheat:** Never disables VBS, HVCI (Memory Integrity), Secure Boot, TPM 2.0, or Defender Real-Time Protection. No kernel drivers, no memory hooks, and `IFEO` priority is strictly CS2-only so VAC, FACEIT AC, Riot Vanguard, EAC, and BattlEye stay completely untouched.
- **Security & Least Privilege:** Boot/logon GPU tuning scripts and baseline backups (`baseline_backup.json`, `defender_added.json`, `nvidia_drs_backup`) live in admin-only `C:\Program Files\WindowsHero\` with explicit `SYSTEM`/`Administrators`-only write ACLs (and allowlist validation on Restore All). Upgrades automatically remove any legacy user-profile `Apply_GPU_OC_AtLogon.ps1` task/script and bare `cs2.exe` Defender exclusion. Never disables BitLocker automatic Device Encryption.
- **Hardware Guards:**
  - **Laptops:** Never disables Hibernation, never touches DC battery power plans, keeps GPU power limit at stock 100%, and protects Modern Standby.
  - **HDD boot drives:** Keeps `SysMain` and Prefetch enabled automatically.
  - **Wi-Fi / Printers / VLANs:** Never disables `WlanSvc` or tunes Wi-Fi/VPN adapters, keeps `Spooler` running if any local or network printer exists, and protects active VLAN tags.
  - **CPUs under 8C/16T & Intel 6P Hybrid:** Keeps safe defaults without forcing Core-0 exclusion.

---

## Quick FAQ

**Will this double my FPS?**
No. If you already have a clean Windows install, OS tweaks mostly cut out background stutters and network jitter. If you have RGB software, overlays, default power/NIC settings, or stock GPU clocks, the improvement is much more noticeable. The single biggest 1% low FPS jump (`+10–25%`) comes from BIOS (EXPO/XMP, RAM sub-timings, and PBO/Boost), which Tab 3 walks you through for your exact hardware.

**How do I undo everything?**
Open WindowsHero and click **Restore All** — it restores every modified registry key, policy, power plan, service, scheduled task, Defender exclusion, network setting, shortcut, CS2 config, and GPU clock from the admin-locked `C:\Program Files\WindowsHero\backups\baseline_backup.json`. *(Removed optional Microsoft Store bloat apps are not automatically reinstalled; you can reinstall any of them anytime from Microsoft Store or `winget`, or uncheck Safe Debloat in **Customize** before optimizing.)* If you only want your game graphics back, click **Restore CS2 / FPS Video Config** instead.

**Can I read or run it locally instead of `irm | iex`?**
Yes — the entire tool is a single file: [`WindowsHero.ps1`](WindowsHero.ps1). Download it, inspect it, and run it in an Admin PowerShell window:
```powershell
powershell -ExecutionPolicy Bypass -File .\WindowsHero.ps1
```

**Can I force Light or Dark mode?**
It picks up your Windows theme automatically on startup. If you run it locally, you can also pass `-LightTheme` or `-DarkTheme`:
```powershell
powershell -ExecutionPolicy Bypass -File .\WindowsHero.ps1 -LightTheme
```

**CLI switches (headless):**
```powershell
powershell -ExecutionPolicy Bypass -File .\WindowsHero.ps1 -AuditOnly    # Print full hardware/OS audit in terminal
powershell -ExecutionPolicy Bypass -File .\WindowsHero.ps1 -ApplyAll     # Run 1-Click Optimize without GUI
powershell -ExecutionPolicy Bypass -File .\WindowsHero.ps1 -Revert       # Run Restore All without GUI
```

---

## Companion tools

- [**WinJitterLab**](https://github.com/WinOptimusPrime/WinJitterLab) — Standalone network bufferbloat & jitter tool.
- [**WinCS2Lab**](https://github.com/WinOptimusPrime/WinCS2Lab) — Standalone CS2-focused Windows 11 optimizer.
