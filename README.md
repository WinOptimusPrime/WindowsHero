<div align="center">

![WindowsHero — All-in-One Windows 11 Competitive Gaming, Bufferbloat & BIOS/RAM Studio](./assets/windowshero-hero.jpg)

# WindowsHero

**400+ FPS Consistency. Low Ping. Zero Bloat. 100% Reversible.**

*The open-source Windows 11 competitive gaming studio for **CS2, Valorant, Apex Legends, Fortnite, Overwatch 2, Call of Duty, Rainbow Six Siege &amp; every PC game** — 1-click reversible OS tuning, live bufferbloat &amp; server route lab, anti-cheat-safe BIOS/RAM telemetry, and zero-Afterburner GPU Auto-OC in one auditable PowerShell app.*

[![Version](https://img.shields.io/badge/version-v1.0.0-6366F1?style=flat-square)](https://github.com/WinOptimusPrime/WindowsHero)
[![Platform](https://img.shields.io/badge/Windows_10%2F11-PowerShell_5.1%2B-18181B?style=flat-square&logo=windows11&logoColor=white)](https://winoptimusprime.github.io/WindowsHero/)
[![Games](https://img.shields.io/badge/CS2_%7C_Valorant_%7C_Apex_%7C_Fortnite_%7C_All_FPS-Auto--Detected-38BDF8?style=flat-square)](#multi-game-auto-detection--anti-cheat-rules)
[![Anti-Cheat](https://img.shields.io/badge/VAC_%7C_FACEIT_%7C_Vanguard_%7C_EAC_%7C_BattlEye-100%25_Safe-10B981?style=flat-square)](#anti-cheat-safety--1-click-factory-revert)
[![Zero Kernel Drivers](https://img.shields.io/badge/Kernel_Drivers-Zero_(No_WinRing0)-059669?style=flat-square)](#tab-3--anti-cheat-safe-bios--ram-optimizer)
[![License](https://img.shields.io/badge/License-MIT-27272A?style=flat-square)](LICENSE)

**[Interactive Website](https://winoptimusprime.github.io/WindowsHero/)** &nbsp;&middot;&nbsp; **[Inspect `WindowsHero.ps1`](WindowsHero.ps1)** &nbsp;&middot;&nbsp; **[BIOS &amp; RAM Guide](#tab-3--anti-cheat-safe-bios--ram-optimizer)** &nbsp;&middot;&nbsp; **[GPU Auto-OC](#universal-zero-afterburner-gpu-auto-oc)** &nbsp;&middot;&nbsp; **[Safety &amp; Revert](#anti-cheat-safety--1-click-factory-revert)**

</div>

---

## Quick Launch (Zero Install — Inspect First)

Stop paying $50 for obfuscated batch scripts that silently break Windows Update or trip anti-cheat. **Read every line of [`WindowsHero.ps1`](WindowsHero.ps1) first**, then press **Win + X** &rarr; **Terminal (Admin)** and run:

```powershell
irm https://raw.githubusercontent.com/WinOptimusPrime/WindowsHero/main/WindowsHero.ps1 | iex
```

> **Zero `.exe` installers. Zero kernel drivers. Zero background tray daemons.** Before touching a single setting, WindowsHero creates a Windows System Restore Point and locks an immutable Read-Only pre-change snapshot at `%USERPROFILE%\WindowsHero\baseline_backup.json` so **1-Click Factory Revert All** restores your PC cleanly anytime.

---

## One Studio. Three Purpose-Built Tabs.

| Tab | What It Replaces | Core Capabilities |
| :--- | :--- | :--- |
| **1. `1-Click Optimize`** | Sketchy paid tweak packs, debloaters, MSI Afterburner | **15 modular Windows 11 &amp; multi-game optimizations** (`Customize 15/15`), auto-detection across **9 competitive FPS titles**, **115+ privacy &amp; AI/Recall policies**, **29 safe bloat apps**, **40+ services**, **75 tasks**, conditional **Penalty Software Audit** (with `% FPS` impact), **Vendor-Exclusive Native GPU Auto-OC** (`nvml.dll` / `amdadlx64.dll`), and **Match-Day Action Tiles**. |
| **2. `Network & Bufferbloat Lab`** | Browser speedtests &amp; separate ping plotters | **90th-percentile Download/Upload area sparklines**, **shared-scale 3-phase latency box-plots** (`Unloaded` / `Download` / `Upload`), real-time interpolated latency waveform, `Received 100%` delivery bar, `FPS Gaming` / `Streaming` / `Voice` quality scores, **`A+` to `F` Bloat Grade**, and a **Zoomed Regional `FROM -> TO` route map** for **Valve CS2, Riot Valorant &amp; FACEIT** servers worldwide. |
| **3. `BIOS & RAM Optimizer`** | `WinRing0`-based memory readers &amp; scattered forum threads | **Anti-cheat-safe live SMBIOS Type 17 / WMI inspector** (RAM speed, EXPO/XMP status, Dual-Channel, Rank `1R`/`2R`, Voltage, Part-Number &rarr; IC Die decoder, BIOS age, live CPU Boost/PBO delta, ReBAR) + **auto-detected platform-exclusive BIOS &amp; RAM timing guide** (AMD AM5, AMD AM4, or Intel). |

---

## Multi-Game Auto-Detection &amp; Anti-Cheat Rules

WindowsHero automatically scans **Steam**, **Riot Games**, **Epic Games**, **Battle.net**, and **EA App** manifests on launch — zero slow disk scanning — and adapts seamlessly whether you play **CS2, Valorant, Apex, Fortnite, or all of them**:

| Detected Competitive Game | Executable | Automatic Safe Optimizations Applied |
| :--- | :--- | :--- |
| **Counter-Strike 2** | `cs2.exe` | High-Perf GPU (`GpuPreference=2`), High DPI override, Defender path exclusion, Reflex-safe NVIDIA DRS, verified `cs2_video.txt` + `+engine_low_latency_sleep_after_client_tick true` / `-nojoy` (or `-noreflex` on 8C/16T+ `@ <=1280x960`), topology-aware No-Core-0 &amp; FACEIT/VAC-safe `IFEO` priority |
| **Valorant** | `VALORANT-Win64-Shipping.exe` | High-Perf GPU (`GpuPreference=2`), High DPI override, Defender path exclusion, Reflex-safe NVIDIA DRS, Match Mode protection (`vgc` / `vgtray` / `RiotClientServices` untouched) — **ZERO `IFEO` / priority / affinity edits** |
| **Apex Legends** | `r5apex.exe` / `r5apex_dx12.exe` | High-Perf GPU, High DPI override, Defender path exclusion, Reflex-safe DRS, Match Mode protection — **ZERO `IFEO` edits** |
| **Fortnite** | `FortniteClient-Win64-Shipping.exe` | High-Perf GPU, High DPI override, Defender path exclusion, Reflex-safe DRS, Match Mode protection — **ZERO `IFEO` edits** |
| **Overwatch 2** | `Overwatch.exe` | High-Perf GPU, High DPI override, Defender path exclusion, Reflex-safe DRS, Match Mode protection — **ZERO `IFEO` edits** |
| **Call of Duty** | `cod.exe` | High-Perf GPU, High DPI override, Defender path exclusion, Reflex-safe DRS, Match Mode protection — **ZERO `IFEO` edits** |
| **Rainbow Six Siege** | `RainbowSix.exe` | High-Perf GPU, High DPI override, Defender path exclusion, Reflex-safe DRS, Match Mode protection — **ZERO `IFEO` edits** |
| **Marvel Rivals** | `Marvel-Win64-Shipping.exe` | High-Perf GPU, High DPI override, Defender path exclusion, Reflex-safe DRS — **ZERO `IFEO` edits** |
| **PUBG** | `TslGame.exe` | High-Perf GPU, High DPI override, Defender path exclusion, Reflex-safe DRS — **ZERO `IFEO` edits** |

> **Don't play CS2?** CS2-specific modules automatically mark `N/A (OK)` when CS2 is not installed, so Valorant-only, Apex-only, and Fortnite-only players still reach **100% Gaming Readiness** effortlessly!

---

## Realistic Expectations — What Actually Moves Your 1% Low FPS

WindowsHero separates **high-impact hardware &amp; clutter fixes** from **subtle, PC-dependent OS consistency tweaks**:

- **A brand-new, totally clean Windows 11 install** already performs reasonably well; OS fine-tuning delivers roughly **2–5% consistency**, smoother frametimes, and sub-ms NIC pacing.
- **Most real-world gaming PCs are NOT clean.** RGB suites (`Armoury Crate`, `iCUE`, `NZXT CAM`, `MSI Center`, `GCC`, `L-Connect`), overlays &amp; auto-clippers (`Overwolf`, `Medal.tv`, `SteelSeries Moments`, `Discord Overlay`), continuous sensor pollers (`HWiNFO`, `RTSS`, `Afterburner`), third-party AV suites, and background telemetry tasks commonly steal **10–25% of your 1% low FPS** across CS2, Valorant, Apex, and Fortnite.
- **Hardware-First Reality:** The **single largest real 1% Low FPS lever (`+10–25%` on CPU-bound rigs)** is in your **BIOS** — specifically **EXPO/XMP**, **tightened RAM secondary timings** (`tREFI`, `tRFC`, `tRRDS/L`, `tFAW`), and **AMD PBO Curve Optimizer / Intel Boost &amp; Undervolt**. Tab 3 walks you through this step-by-step for your exact platform.

### Expected Impact Breakdown

| Layer | Expected Impact | Technical Reality &amp; Trade-Off |
| :--- | :--- | :--- |
| **BIOS RAM Timings + EXPO/XMP + PBO/Boost** *(Tab 3 Guide)* | **Highest (`+10–25%` 1% Low FPS)** | Windows scripts cannot write BIOS registers. Enabling EXPO/XMP, locking 1:1 fabric/gear ratios, and tightening secondary timings (`tREFI`, `tRFC`, `tRRDS/L`, `tFAW`) delivers the biggest CPU-bound frametime gain across every competitive FPS. |
| **Penalty Software Audit** *(Tab 1, Conditional)* | **High (`+10–25%` 1% Lows on cluttered PCs)** | Stays hidden on clean PCs; appears **only** when known FPS-draining third-party apps are installed, showing estimated `%` impact + 1-click Windows Uninstall shortcut (**never** auto-uninstalls your software). |
| **Native Driver GPU Auto-OC** *(NVIDIA NVML &amp; AMD ADLX)* | **High (`+4–8%` GPU FPS)** | Applies a safe stock-voltage curve directly via your signed GPU driver (`nvml.dll` or `amdadlx64.dll`) and exits immediately — **0% background sensor polling overhead**. |
| **Display MPO ON, Flip-Model, Raw Mouse &amp; Balanced Plan** | **Real Anti-Stutter Hygiene** | Fixes common misconfigurations: broken "Ultimate Performance" plans on AMD X3D / Intel Hybrid CPUs, Pointer Precision acceleration, Game DVR, disabled MPO, or laptop/AM5 iGPU fallback. |
| **1.0 Gbps Full Duplex BNG Pacing** *(Default on 2.5GbE+ NICs)* | **High (ISP-dependent)** | Prevents bursty 2.5GbE+ Ethernet ports from flooding ~1 Gbps ISP BNG queues. Auto-skipped if Tab 2 detects a true `>1.3 Gbps` ISP plan or on `&le;1G` NICs; toggleable in **Customize**. |
| **Low-Jitter NIC (`TX/RX=512`, IntMod/EEE Off) &amp; Safe `BBRv2`** | **Small–Moderate (Sub-ms Pacing)** | Removes ~0.2–1.0 ms of NIC coalescing/EEE jitter. `BBRv2` tames *background TCP traffic* (FPS games use UDP), gated strictly on Win11 `22621+` with 6 live loopback stress tests &amp; CUBIC auto-rollback. |
| **115+ Privacy Policies, 29 Bloat Apps, 40+ Services, 75 Tasks** | **Small / Frametime Consistency** | Prevents mid-match telemetry/AI/update CPU wakes and lowers idle RAM without breaking Store, Xbox/Game Pass saves, OneDrive, Printers, Audio, or Defender. |
| **`DisablePagingExecutive`, `Prefetch=0`, `MMCSS`, `AFD=1500`, `TcpAckFrequency`, `TCPNoDelay`, `NoCore0`** | **Low / Minimal / PC-Dependent** | Included for enthusiast completeness, clearly documented in code, hardware-gated, and individually toggleable in **`Customize (15/15)`**. Benchmark on your own rig. |

---

## Universal Hardware &amp; Safety Guards

Every optimization in WindowsHero runs behind automatic hardware and OS detection — zero blind registry blasts:

| Hardware / OS Condition | Automatic WindowsHero Protection |
| :--- | :--- |
| **Laptops &amp; Batteries** (`Win32_SystemEnclosure` + `Win32_Battery`) | **NEVER** disables Hibernation (`powercfg /h off`). Strictly applies AC-only (`/setacvalueindex`) power tuning (never touches DC battery profiles). Preserves S0ix Modern Standby (`PowerThrottling` &amp; `USB\ROOT_HUB` protected). Hard-clamps GPU Power Limit to stock `100%` and skips boot OC on battery. |
| **HDD vs. SSD/NVMe OS Drive** (`C:` Partition &rarr; PhysicalDisk) | Disables `SysMain`, `EnablePrefetcher=0`, and `EnableSuperfetch=0` **ONLY** when the `C:` OS drive is confirmed SSD/NVMe — never degrades HDD systems. |
| **RAM Capacity Thresholds** | `DisablePagingExecutive=1` **ONLY** on `&ge;16 GB` RAM; `MemoryCompression` / `PageCombining` / `ApplicationPreLaunch` OFF **ONLY** on `&ge;24 GB` RAM (all 3 exact booleans snapshotted &amp; restored). |
| **4C/8T, 6C/12T, 8C/8T &amp; Intel 6P Hybrid CPUs** | Unified Win32 topology gate (`GetLogicalProcessorInformationEx`) protects `i5-12600K/13600K/14600K`, `Core Ultra 5 245K`, `185H/285H`, and `&lt;8C/16T` chips with safe defaults (no Core-0 starvation, Reflex ON). |
| **8C/16T+, Intel 8P+ Hybrid &amp; AMD Dual-CCD X3D** | Enables Intel Thread Director (`HeteroPolicy=4`, `SchedPolicy=2`), topology-aware No-Core-0 for Steam/CS2 (`Core0Mask=0x1` on non-SMT Arrow Lake, `0x3` on SMT/HT), and protects/audits `amd3dvcacheSvc` + Game Bar on Dual-CCD X3D (`7900X3D/7950X3D/9900X3D/9950X3D`). |
| **Wi-Fi vs. Wired Ethernet &amp; Active VLANs** | Flags a clear `WARN` advising wired Ethernet if you game on Wi-Fi, while **NEVER** disabling `WlanSvc`, `RmSvc`, or `WFDSConMgrSvc` or tuning Wi-Fi/VPN/Virtual adapters. Protects active VLAN tags (`VlanID &gt; 0`) and skips PCI MSI writes on USB-Ethernet adapters. |
| **Windows 10, Windows 11 &amp; Windows 11 IoT Enterprise LTSC** | Full support for **Windows 11 Home / Pro / Enterprise / 24H2 IoT Enterprise LTSC** and **Windows 10 22H2/LTSC**. Pre-stripped LTSC services, tasks, Store/AppX packages &amp; Defender checks are safely guarded, `BBRv2` &amp; UDP `URO` auto-gate to `Build &ge; 22621`, and AMD ADLX runs in an isolated child process so Driver-Only / Minimal / LTSC drivers can never crash the app. Checks local &amp; SMB network printers (`HKCU:\Printers\Connections`) so `Spooler` is disabled **ONLY** when zero physical printers exist. |
| **Anti-Cheat &amp; Core Windows Features** | **NEVER** disables VBS, HVCI (Memory Integrity), Secure Boot, TPM 2.0, Defender Real-Time Protection, MPO, Store, Xbox/Game Pass saves, OneDrive, Clipboard History, Edge Passwords, Bluetooth, or Audio. Match Mode preserves all 9 games + anti-cheats (`vgc`, `vgtray`, `FACEIT`, `csrss`, `MsMpEng`, `amd3dvcacheSvc`). |

---

## Tab 1 — What `1-Click Optimize` Delivers

<table align="center" width="100%">
  <tr>
    <td width="50%" valign="top">
      <h3>Universal CPU Topology, Power &amp; Multi-Game Engine</h3>
      <ul>
        <li><strong>Intel Hybrid / Arrow Lake &amp; AMD Ryzen / X3D Aware:</strong> Activates native Windows <code>Balanced</code> + Windows 11 <strong>Best Performance</strong> AC overlay, tunes Intel Thread Director (<code>HeteroPolicy=4</code>, <code>SchedPolicy=2</code>, <code>ShortSchedPolicy=2</code>), and verifies <code>amd3dvcacheSvc</code> on Dual-CCD X3D.</li>
        <li><strong>Zero-Wake Latency:</strong> Sets Disk Turn Off, NVMe Primary/Secondary Idle, AHCI LPM, Wake Timers, PCIe ASPM &amp; USB Selective Suspend to <code>0</code> (AC-only; S0ix laptop-safe).</li>
        <li><strong>All 9 Competitive FPS Titles Tuned Safely:</strong> Pins every detected game EXE to <code>GpuPreference=2</code> (stops laptop/AM5 iGPU fallback), applies High DPI scaling override, adds Defender exclusions, and keeps Reflex-safe NVIDIA DRS clean — while keeping <code>IFEO</code> strictly CS2-only so Vanguard/EAC/BattlEye stay 100% untouched.</li>
        <li><strong>Verified CS2 High-FPS Profile (When Installed):</strong> Adds <code>+engine_low_latency_sleep_after_client_tick true</code> &amp; <code>-nojoy</code> when Reflex is ON (or <code>-noreflex</code> on 8C/16T+ NVIDIA `@ &le;1280x960`), preserves <code>r_player_visibility_mode="1"</code> &amp; <code>Dynamic Shadows=All</code>, caps <code>MSAA &le; 2x</code>, and sets topology-aware Steam/CS2 No-Core-0.</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>Raw Input, Display MPO, Steam WebView &amp; Privacy Trim</h3>
      <ul>
        <li><strong>1:1 Input &amp; Display Stack:</strong> Disables Pointer Precision, live-applies exact <code>6/11</code> sensitivity (keeps <code>MouseDataQueueSize</code> stock for 4K/8KHz mice), crisp Keyboard repeat (<code>0/31</code>), StickyKeys OFF, locks monitor to <strong>Max Hz</strong>, keeps <strong>MPO ON</strong>, enables <strong>HAGS</strong> (<code>HwSchMode=2</code>), and merges DirectX <code>Flip-Model + VRR</code>.</li>
        <li><strong>Steam WebView Low-Overhead Mode:</strong> Disables <code>GPUAccelWebViewsV3</code>, H.264 HW decode &amp; smooth scrolling so <code>steamwebhelper.exe</code> stops stealing GPU/DWM cycles while keeping Shift+Tab &amp; invites working.</li>
        <li><strong>115+ Win11 23H2–25H2 Privacy &amp; AI/Recall Policies:</strong> Disables Copilot, Recall, Click-to-Do, Notepad/Paint AI, Telemetry/CEIP/WER, UWP Background Apps, Startup Delay, Explorer Preloading, Fast Startup, Search Highlights, Lockscreen/Start suggestions &amp; Edge Startup Boost/Background Mode.</li>
        <li><strong>Clean Footprint:</strong> Removes <strong>29 safe consumer bloat apps</strong>, trims <strong>40+ safe background services</strong> (printer &amp; Wi-Fi guarded) &amp; disables <strong>75 periodic telemetry/CPU-spike scheduled tasks</strong>.</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>RAM, PCIe MSI, NVIDIA DRS &amp; Universal Shader Rebuild</h3>
      <ul>
        <li><strong>Smart Memory &amp; Storage Hygiene:</strong> Disables Hibernation (<code>powercfg /h off</code>, desktop-only), sets <code>EnableSuperfetch=0</code> &amp; <code>EnablePrefetcher=0</code> (SSD/NVMe OS drive only), <code>DisablePagingExecutive=1</code> (&ge;16 GB), and Memory Compression OFF (&ge;24 GB).</li>
        <li><strong>Hardware-Safe PCIe MSI Mode:</strong> Enables MSI across GPU, USB xHCI Host Controllers, NIC &amp; HD Audio only where the device natively supports MSI, alongside <code>GlobalTimerResolutionRequests=1</code> and MMCSS Games priority.</li>
        <li><strong>Universal Shader Cache Rebuild:</strong> Purges DirectX (<code>D3DSCache</code>), NVIDIA, full AMD Radeon, Intel Arc/iGPU &amp; Steam shader caches cleanly while preserving game configs.</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>Vendor-Agnostic Low-Jitter Ethernet &amp; Safe BBRv2</h3>
      <ul>
        <li><strong>Universal NIC Support (Realtek, Intel I219/I225/I226, Killer, Marvell, Broadcom):</strong> Disables Interrupt Moderation, Flow Control, EEE, SIPS, Green Ethernet, GigaLite, Modern Standby, LSOv2, RSC, ARP/NS Offload, Wake-on-LAN, OS NIC Power Management &amp; <code>ms_pacer</code> while keeping HW Checksums ON.</li>
        <li><strong>Empirically Tuned Ring Buffers &amp; IRQ:</strong> Sets <code>TX=512 / RX=512</code> (snapped to driver step), NIC <strong>MSI-X Mode &amp; High IRQ Priority</strong>, OS <code>UDP URO/USO=disabled</code>, <code>AFD=1500</code>, <code>TcpAckFrequency=1</code>, <code>TCPNoDelay=1</code> &amp; optional Cloudflare DNS (<code>1.1.1.1</code> / <code>1.0.0.1</code>).</li>
        <li><strong>Safe Win11 <code>BBRv2</code> + Kernel Pacing (<code>always</code>):</strong> Disables IPv4/IPv6 <code>loopbacklargemtu</code> first (prevents Win11 Steam/Discord/Riot client crashes), runs <strong>6 live loopback stress tests</strong>, and auto-rolls back to CUBIC on any failure.</li>
        <li><strong>Smart <code>1.0 Gbps</code> BNG Pacing:</strong> Caps <code>2.5GbE+</code> NICs to 1.0 Gbps Full Duplex by default to prevent bursty ISP router queuing (auto-skipped on true <code>&gt;1.3 Gbps</code> plans or <code>&le;1G</code> NICs).</li>
      </ul>
    </td>
  </tr>
</table>

---

## Universal Zero-Afterburner GPU Auto-OC

WindowsHero's Tab 1 GPU card is **vendor-exclusive** — it detects your exact GPU vendor and renders ONLY your card's native controls (zero cross-vendor clutter, zero unsigned kernel drivers):

- **NVIDIA GeForce (Primary = Native Driver `nvml.dll`, Confirmed Live):** Applies your card's safe stock-voltage Core/Mem curve &amp; Power Limit directly through NVIDIA's signed driver library and persists silently via a `SYSTEM` logon task (`WindowsHero_Apply_GPU_OC_AtLogon`) with **0% MSI Afterburner running or polling in the background**. Automatically falls back to silent apply-and-close Afterburner **only** if an older driver/GPU returns NVML unsupported.
- **AMD Radeon (Primary = Native Driver `amdadlx64.dll` ADLX COM API):** Talks directly to AMD's signed Adrenalin library (`GPUTYPE_DISCRETE` desktop GPUs only — automatically skips AM5 iGPUs and laptops), reads live clock/temp/load/power telemetry, applies safe stock-voltage RDNA 4 / RDNA 3 / RDNA 2 tuning, reverts cleanly via `ResetToFactory`, and exports an importable Adrenalin XML profile (`%USERPROFILE%\WindowsHero\WindowsHero_Radeon_SafeOC.xml`) if `amdadlx64.dll` is unavailable.
- **Intel Arc / iGPU:** Clean Intel Graphics telemetry, full Intel `Local`/`LocalLow` shader cache cleanup, and safe discrete Arc (`B580/B570/A770/A750`) desktop tuning references — zero unsafe drivers.

<details>
<summary><strong>View All Supported NVIDIA &amp; AMD Radeon Safe Stock-Voltage Profiles (45+ Desktop &amp; Laptop Models)</strong></summary>

#### NVIDIA GeForce (Native `nvml.dll`)

| Series | Models Covered | Core / Mem / Power Limit | Notes |
| :--- | :--- | :--- | :--- |
| **RTX 50** | 5090 | `+200` / `+1500` / `100%` | Blackwell GDDR7 (stock `100%` PL for 12V-2x6 safety) |
| **RTX 50** | 5080, 5070 Ti | `+250` / `+1500` / `105%` | Blackwell GDDR7 safe stock-voltage curve |
| **RTX 50** | 5070, 5060 Ti, 5060, 5050 | `+175` to `+225` / `+1000` to `+1500` / `105%` | Blackwell safe stock-voltage curve |
| **RTX 40** | 4090 | `+150` / `+1000` / `100%` | Ada Lovelace (stock `100%` PL for 12VHPWR safety) |
| **RTX 40** | 4080S, 4080, 4070 Ti S, 4070 Ti, 4070S, 4070 | `+150` to `+175` / `+1000` to `+1200` / `102–103%` | Ada Lovelace verified stock-voltage curve (live-verified on 4070 Ti SUPER) |
| **RTX 40** | 4060 Ti, 4060 | `+150` / `+900` / `105%` | Ada Lovelace GDDR6 safe stock-voltage curve |
| **RTX 30** | 3090 Ti, 3090 | `+90` / `+600` / `100%` | Ampere GDDR6X (stock `100%` PL for VRAM thermals) |
| **RTX 30** | 3080 Ti, 3080, 3070 Ti, 3070, 3060 Ti, 3060, 3050 | `+100` to `+125` / `+650` to `+850` / `102–105%` | Ampere safe stock-voltage curve |
| **RTX 20 / GTX 16** | 2080 Ti–2060, 1660 Ti–1650 | `+90` to `+105` / `+500` to `+700` / `100–104%` | Turing safe stock-voltage curve |
| **Laptop / Mobile** | RTX 50 / 40 / 30 / 20 &amp; GTX 16 Laptop | `+60` to `+100` / `+250` to `+400` / `100%` | Hard-clamped `100%` stock PL; skips boot OC on battery |

#### AMD Radeon (Native `amdadlx64.dll` — Desktop Discrete Only)

| Architecture | Models Covered | Core Max / VRAM / Timing / PL | Notes |
| :--- | :--- | :--- | :--- |
| **RDNA 4** | RX 9070 XT, 9070, 9060 XT | `+75 MHz` / `+100 MHz` / `Fast Timing` / `+10%` | Stock voltage; values clamped to driver step range |
| **RDNA 3** | RX 7900 XTX, 7900 XT, 7900 GRE, 7800 XT, 7700 XT, 7600 | `+100 MHz` / `+100 MHz` / `Default` / `+10%` | Keeps Memory Timing `Default` to prevent silent GDDR6 ECC FPS regression |
| **RDNA 2** | RX 6950 XT–6600 | `+75 MHz` / `+75 MHz` / `Fast Timing` / `+10%` | Stock voltage; 1-click `ResetToFactory` revert |

</details>

---

## Tab 2 — Live Network &amp; Bufferbloat Lab

No browser scheduling overhead, no separate network tool needed — Tab 2 runs native compiled C# async sockets + sub-millisecond ICMP / TCP 443 probing right inside WindowsHero:

- **90th-Percentile Area Sparklines:** Live Download (`#F59E0B`) and Upload (`#A78BFA`) throughput sampled in 100 ms buckets with a dashed `90th percentile` reference line and gradient area fill.
- **Shared-Scale 3-Phase Latency Box-Plots:** Measures `Unloaded` &rarr; `Latency during Download` &rarr; `Latency during Upload` concurrently and plots `Min / Q1 / Median / Q3 / P95` whiskers, IQR boxes, scatter dots, and `+bloat ms` deltas on one shared millisecond axis.
- **Competitive Quality Ratings &amp; Bufferbloat Grade:** Live 5-pip scores for **`FPS Gaming`**, **`Streaming`**, and **`Voice / RTC`**, a full-width **`Received 100%`** packet delivery bar, and your **`A+` (`&le;5 ms`) to `F` (`&gt;150 ms`)** Bloat Grade.
- **Real-Time Live Latency Waveform &amp; Continuous Loop:** Smooth interpolated latency/jitter oscilloscope backed by rate-limit-safe ~5Hz probing + automatic TCP 443 RTT fallback for Riot Valorant relays so servers never falsely time out.
- **Zoomed Regional `FROM -> TO` Route Map:** Auto-zooms to your region with `+`, `-`, `Region`, and `World` controls, glowing curved Bezier route arc with live mid-arc RTT badge, filterable **Valve CS2**, **Riot Valorant**, and **FACEIT** servers across Europe, North America, Asia-Pacific, and South America, and **100% anonymized route metadata** (no personal IP, city, or ISP exposed).

> **Network Physics Note:**
> - **GPON / XGS-PON Fiber (`↑1–2 ms` upload jitter):** Shared upstream TDMA polling (DBA) on residential fiber adds an unavoidable ~1–2 ms window that cannot be eliminated in Windows.
> - **Multi-Device Household Bufferbloat:** If other devices on your LAN saturate your link while you game, only a router running **OpenWrt CAKE / FQ-CoDel SQM** can guarantee network-wide `A+` isolation across the whole household.

---

## Tab 3 — Anti-Cheat-Safe BIOS &amp; RAM Optimizer

> **Hardware First:** Most real competitive FPS 1% Low gains (**`+10% to +25%`** in CS2, Valorant, Apex &amp; Fortnite on CPU-bound rigs) come from **BIOS RAM Timings, EXPO/XMP, and PBO / Intel Boost** — not Windows registry tweaks.

### Zero-`WinRing0` Live Hardware Inspector &amp; Personalized Extra-FPS Gain Estimator
Inside the desktop app, Tab 3 reads your hardware using **100% native signed Windows SMBIOS &amp; WMI APIs** — **WindowsHero never loads unsigned `WinRing0` kernel drivers so VAC, FACEIT AC &amp; Riot Vanguard stay 100% safe** (live secondary sub-timings like `tREFI`/`tRFC`/`tFAW` are verified directly in BIOS):
- **Live CPU OC &amp; RAM Telemetry:** Reads configured MT/s, EXPO/XMP vs. JEDEC status, Dual-Channel vs. Single-Channel warning, soldered LPDDR4/5 laptop detection, Voltage, Rank (`1R`/`2R`), JEP106 manufacturer ID, Part-Number &rarr; IC Die &amp; primary CL decoder, motherboard model, BIOS age (`>18 months` flag), universal Resizable BAR / SAM status, and **Live CPU Boost / OC Status** (`PBO / Boost Active` vs. `Stock Boost — PBO/Turbo Available` vs. `Boost Limited`).
- **Personalized Extra-FPS Gain Calculator:** Dynamically calculates how much extra **1% Low FPS** your specific rig can still unlock from BIOS tweaks (`Single-Channel`: `+15–30%`, `EXPO/XMP OFF`: `+10–18%`, `ReBAR OFF`: `+3–6%`, `PBO/Turbo/Undervolt`: `+5–10%`, `Secondary Sub-Timings`: `+5–10%`) and displays a side-by-side **`Setting | Your Current Value | Optimal Target | Est. Extra FPS`** table.
- **Auto-Detected Motherboard-Brand BIOS Navigation:** Detects `ASUS`, `MSI`, `Gigabyte`, or `ASRock` directly from `Win32_BaseBoard` and shows the exact entry key + click-by-click menu path for your exact board and CPU platform (zero Intel clutter on AMD PCs; zero AMD clutter on Intel PCs).

#### Exact BIOS Menu Paths by Motherboard Brand (Auto-Detected in App)

| Motherboard Brand | BIOS Key | AMD (AM5 / AM4) Menu Path | Intel (LGA1700 / 1851 / 1200) Menu Path | Save |
| :--- | :--- | :--- | :--- | :--- |
| **ASUS** | `Del` / `F2` | `F7 Advanced` &rarr; `Ai Tweaker` (`EXPO`, `DRAM Timing Control`) + `Advanced > AMD Overclocking > PBO` | `F7 Advanced` &rarr; `Ai Tweaker` (`XMP`, `DRAM Timing Control`, `Internal CPU Power Management`) | `F10` |
| **MSI** | `Del` | `F7 Advanced` &rarr; `OC` (`EXPO / A-XMP`, `Advanced DRAM Configuration`, `Advanced CPU Configuration`) | `F7 Advanced` &rarr; `OC` (`XMP`, `Advanced DRAM Configuration`, `Advanced CPU Configuration`) | `F10` |
| **Gigabyte** | `Del` | `F2 Advanced` &rarr; `Tweaker` (`EXPO`, `Advanced Memory Settings`) + `Settings > AMD Overclocking` | `F2 Advanced` &rarr; `Tweaker` (`XMP`, `Advanced Memory Settings`, `Advanced CPU Settings`) | `F10` |
| **ASRock** | `F2` / `Del` | `F6 Advanced` &rarr; `OC Tweaker` (`DRAM Profile`, `DRAM Timing Configuration`) + `Advanced > AMD Overclocking` | `F6 Advanced` &rarr; `OC Tweaker` (`DRAM Profile`, `DRAM Timing Configuration`, `CPU Configuration`) | `F10` |

<details open>
<summary><strong>AMD AM5 Guide (Ryzen 7000 / 9000 / X3D + DDR5)</strong></summary>

1. **Update AGESA BIOS &amp; Chipset Drivers:** Flash the latest stable motherboard BIOS for improved DDR5 training, lower latency, and X3D scheduling fixes.
2. **Enable EXPO (`6000–6200 MT/s`):** Never leave DDR5 at stock `4800 MT/s` JEDEC.
3. **Lock 1:1 Memory Controller Ratio:** Set **`UCLK = MEMCLK` (1:1)**, **`FCLK = 2000–2133 MHz`**, and **`Power Down = Disabled`** *(pair with `Memory Context Restore = Disabled`, or leave both on Auto if you prefer faster boot)*.
4. **Enable PBO + Curve Optimizer:** Set **Precision Boost Overdrive** &rarr; **Curve Optimizer** &rarr; All Cores **`-15` to `-25`** (add `+200 MHz` boost clock override on non-X3D / 9800X3D) and verify stability with **OCCT** / **CoreCycler**.
5. **Enable `Above 4G Decoding`, `Resizable BAR`, and `Global C-States = Enabled`.**

**Safe Daily Secondary Timings — Hynix A/M-Die DDR5-6000** *(Samsung/Micron DDR5: use `tREFI = 32768`, `tRFC = Auto/650`)*

| Parameter | Safe Daily Target | Competitive FPS 1% Low Impact |
| :--- | :--- | :--- |
| **`tREFI`** | **`50000`** *(stock ~11700)* | **Highest (`+5–10%` 1% Lows)** — cuts refresh stalls dramatically |
| **`tRFC`** | **`500`** *(stock ~884)* | **High** — cuts memory refresh latency |
| **`tRRDS` / `tRRDL` / `tFAW`** | `4 / 8 / 20` *(or `8 / 12 / 32`)* | **Moderate–High** — faster bank activation |
| **`tRAS` / `tRC` / `tWR` / `tRTP`** | `30` / `68` / `48` / `12` | **Moderate** — tighter row cycle &amp; write recovery |
| **`tCL` / `tRCD` / `tRP`** | Keep EXPO Stock | Clean stability baseline |
| **`VSOC`** | **`&le; 1.25 V`** *(never `&gt;1.30 V`)* | Hard silicon safety ceiling |

**Verified AM5 Guides &amp; Videos:**
- [Buildzoid (YouTube) — Easy Memory Timings for Hynix DDR5 with Ryzen](https://www.youtube.com/watch?v=dlYxmRcdLVw)
- [Optimum (YouTube) — Ryzen 7000 PBO2 &amp; Curve Optimizer Undervolt Guide](https://www.youtube.com/watch?v=FaOYYHNGlLs)
- [SkatterBencher #82 — Ryzen 7 9800X3D PBO, Curve Optimizer &amp; Curve Shaper](https://skatterbencher.com/2024/11/06/skatterbencher-82-ryzen-7-9800x3d-overclocked-to-5750-mhz/)
- [SkatterBencher #60 — Ryzen 7 7800X3D Tuning Guide](https://skatterbencher.com/2023/04/05/skatterbencher-60-amd-ryzen-7-7800x3d-overclocked-to-5400-mhz/)

</details>

<details>
<summary><strong>AMD AM4 Guide (Ryzen 5000 / 5800X3D / 5700X3D + DDR4)</strong></summary>

1. **Update Latest AGESA BIOS:** Fixes legacy fTPM micro-stutters and unlocks Curve Optimizer on X3D chips.
2. **Enable DOCP / XMP (`3600 MT/s` ideal sweet spot).**
3. **Lock `FCLK = MCLK / 2` (1:1:1 Ratio):** e.g., `1800 MHz` FCLK at `3600 MT/s` DDR4, with **Gear Down Mode (`GDM`) = Enabled**.
4. **Enable PBO2 Curve Optimizer (`-15` to `-30`):** Delivers cooler temps and sustained all-core boost clocks (huge on `5800X3D` / `5700X3D`).
5. **Enable `Above 4G Decoding`, `Resizable BAR (SAM)`, and `CPPC Preferred Cores = Enabled`.**

**Safe Daily Secondary Timings — DDR4-3600**

| Parameter | Safe Daily Target | Competitive FPS 1% Low Impact |
| :--- | :--- | :--- |
| **`tRRDS` / `tRRDL` / `tFAW`** | **`4 / 6 / 16`** | **Highest (`+5–8%` 1% Lows)** — massive DDR4 latency drop |
| **`tRFC`** | `320` (B-Die) / `480–520` (Hynix) / `560` (Micron) | **High** — cuts refresh overhead |
| **`tWR` / `tRTP` / `tRC`** | `16` / `8–10` / `tRP + tRAS` | **Moderate** — tighter row turnaround |
| **`tCL` / `tRCD` / `tRP`** | Keep DOCP / XMP Stock | Clean stability baseline |

**Verified AM4 Guides &amp; Videos:**
- [Optimum (YouTube) — Ryzen 5000 PBO2 Curve Optimizer Guide](https://www.youtube.com/watch?v=dfkrp25dpQ0)
- [integralfx / MemTestHelper (GitHub) — Complete DDR4 Overclocking Bible](https://github.com/integralfx/MemTestHelper/blob/oc-guide/DDR4%20OC%20Guide.md)
- [Actually Hardcore Overclocking (Buildzoid YouTube Channel)](https://www.youtube.com/@ActuallyHardcoreOverclocking)

</details>

<details>
<summary><strong>Intel Guide (12th–14th Gen LGA1700 &amp; Core Ultra 200S LGA1851 — DDR5 &amp; DDR4)</strong></summary>

1. **Update Latest BIOS &amp; Microcode:** Ensure `0x129` / `0x12B+` microcode on 13th/14th Gen LGA1700, or the latest Z890 BIOS + Intel ME firmware on Core Ultra 200S LGA1851.
2. **Enable XMP &amp; Verify Gear Mode:**
   - **DDR5:** `6400–7200 MT/s` in **Gear 2**.
   - **DDR4:** **Gear 1 is MANDATORY** (Gear 2 on DDR4 severely hurts FPS 1% lows).
3. **CPU Power &amp; Boost Profile:**
   - **Core Ultra 200S (LGA1851):** Enable official **Intel 200S Boost** (raises D2D/NGU fabric to `3.2 GHz` under warranty for `+5–7%` 1% Lows).
   - **12th–14th Gen (LGA1700):** Use **Intel Default Settings** (`PL1 = PL2 = 253W` on i7/i9, `181W` on i5) + conservative Vcore offset (`-0.05 V`) to prevent thermal throttling.
4. **IA CEP Rule:** Leave **IA CEP = Auto** at stock voltages; **Disable IA CEP** ONLY if applying a manual undervolt (prevents clock-stretching frametime drops).
5. **Enable `Above 4G Decoding` &amp; `Resizable BAR`.**

**Safe Daily Secondary Timings — Intel DDR5 (Hynix) &amp; DDR4**

| Platform | Parameter | Safe Daily Target | Competitive FPS 1% Low Impact |
| :--- | :--- | :--- | :--- |
| **Intel DDR5** | **`tREFI`** | **`50000–65535`** | **Highest (`+5–10%` 1% Lows)** |
| **Intel DDR5** | **`tRFC`** | `480–560` | **High** — faster refresh turnaround |
| **Intel DDR5** | `tRRDS / tRRDL / tFAW / tWR / tRTP` | `8 / 12 / 32 / 48 / 12` | **Moderate** — tighter bank scheduling |
| **Intel 13th/14th** | **Ring / Cache Ratio** | `45x–50x` *(stable)* | **Moderate** — lowers L3/Ring latency |
| **Intel DDR4** | **Gear + `tREFI` + `tRRDS/L` + `tFAW` + `tWR`** | `Gear 1`, `32768–65535`, `4/6`, `16`, `16` | **High** — maximum DDR4 frametime stability |

**Verified Intel Guides &amp; Videos:**
- [SkatterBencher (YouTube) — Intel 200S Boost Official Tuning Guide](https://www.youtube.com/watch?v=4tXLZboNQ88)
- [SkatterBencher (YouTube) — Core i9-14900K Safe Undervolt &amp; Tuning](https://www.youtube.com/watch?v=wc3PJ2dr9t4)
- [Buildzoid (YouTube) — Z790 Hynix DDR5 Easy Memory Timings](https://www.youtube.com/watch?v=2EqzMcmbR_I)
- [integralfx / MemTestHelper (GitHub) — Complete DDR4 Overclocking Bible](https://github.com/integralfx/MemTestHelper/blob/oc-guide/DDR4%20OC%20Guide.md)

</details>

> **Beginner Safety &amp; Stability Rule:** Stick to safe daily voltages only. If a BIOS RAM timing ever fails to POST, wait **60 seconds** for automatic BIOS memory-training recovery (or clear CMOS). Always validate stability after RAM tuning with **TestMem5 (Absolut/Anta777)**, **OCCT Memory**, or **Karhu** — unstable memory can corrupt Windows files silently.

---

## Anti-Cheat Safety &amp; 1-Click Factory Revert

- **100% Pure Readable PowerShell + Native Signed OS/Driver APIs:** Zero obfuscated code, zero compiled third-party binaries, zero `WinRing0` / WinDivert / NDIS hooks, zero telemetry.
- **Anti-Cheat Requirements Preserved:** Safe with **VAC, FACEIT Anti-Cheat, Riot Vanguard, Easy Anti-Cheat (EAC), and BattlEye**. Never touches VBS, HVCI (Memory Integrity), Secure Boot, TPM 2.0, or Windows Defender Real-Time Protection, and never touches `IFEO` priority/affinity on Vanguard/EAC/BattlEye game EXEs.
- **Immutable Pre-Tool Baseline + 1-Click Revert:** Saves your exact original services (including conditional superset), scheduled tasks, AC power indices, hibernation/MMAgent booleans, USB/NIC properties, DNS, NVIDIA DRS database, and game preferences into `%USERPROFILE%\WindowsHero\baseline_backup.json` (locked Read-Only). Clicking **Factory Revert All** restores every single setting cleanly and resets GPU clocks to stock.

<details>
<summary><strong>CLI Flags (Optional Headless Automation)</strong></summary>

- `.\WindowsHero.ps1` — Launches the 3-tab dark-mode WPF Studio dashboard (default)
- `.\WindowsHero.ps1 -AuditOnly` — Prints live hardware, detected games, CPU topology, RAM/SMBIOS, EXPO/XMP, sensor, and network audit in terminal
- `.\WindowsHero.ps1 -ApplyAll` — Runs 1-Click Full Windows 11 + Multi-Game + Network Optimization headless
- `.\WindowsHero.ps1 -ApplyGpuOC` — Runs 1-Click Native Vendor GPU Auto-OC headless
- `.\WindowsHero.ps1 -Revert` — Runs 1-Click Full Factory Revert headless

</details>

---

<div align="center">
  <sub>MIT License &middot; <a href="https://winoptimusprime.github.io/WindowsHero/">Interactive Website</a> &middot; <a href="https://github.com/WinOptimusPrime/WindowsHero">GitHub Repository</a> &middot; Zero Telemetry</sub>
</div>
