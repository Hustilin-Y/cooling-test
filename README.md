# PC Cooling Test (before / after)

A portable PowerShell toolkit for Windows 10/11 that measures how well a PC is cooled, so you can compare
the same machine before and after maintenance (new thermal paste, cleaning, new fans).

It runs a fixed load scenario, logs every sensor once per second, and builds a summary and a
before/after comparison report. No installation needed: only the built-in PowerShell 5.1 and .NET Framework.

Russian version: [README.ru.md](README.ru.md)

## What it does

1. Asks for a label (`before` / `after`), the room temperature and a GPU load preset.
2. Runs the scenario (about 40 minutes): idle 10 min → FurMark 2 (GPU) 15 min → pause 3 min →
   Cinebench R23 Multi (CPU) 10 min.
3. Reads all sensors through LibreHardwareMonitor: CPU/GPU temperatures, GPU Hot Spot and Memory Junction,
   clocks, fan speeds, power, load.
4. Writes per-phase stats (average, max, min over the last 5 minutes, delta vs. room temperature).
5. `compare.bat` puts two runs side by side and produces CSV + HTML reports. The "avg − room" column
   makes runs comparable even if the room got warmer or colder.

Ctrl+C stops the test safely: the load is closed and everything recorded so far is kept and summarized.

## Example

Real runs from my own PC (i7-8700K, RTX 3080) before and after maintenance:

- [examples/summary-after.txt](examples/summary-after.txt) – per-phase summary of one run
- [examples/compare-before-after.html](examples/compare-before-after.html) – before vs. after comparison

## Usage

| File | What it does |
|---|---|
| `setup-tools.bat` | one-time download of pinned tool versions with SHA256 checks |
| `run-test.bat` | the main test (asks for admin rights) |
| `check-sensors.bat` | quick check which sensors are visible, no load |
| `compare.bat` | compare two runs from `results\` |
| `cleanup.bat` | emergency cleanup if the test window was killed |

Parameters can be passed through the bat file:

```
run-test.bat -Quick
run-test.bat -Preset max
run-test.bat -Label before -RoomTemp 23.5 -Preset custom -FurMarkWidth 2560 -FurMarkHeight 1440 -FullScreen -Msaa 4
```

## Tools

The tools are not stored in the repo. `setup-tools.bat` downloads them from the official sources and
verifies SHA256:

| Tool | Version | Purpose |
|---|---|---|
| LibreHardwareMonitor (library) | 0.9.6 | reading sensors |
| PawnIO | 2.2.0 | driver for CPU and motherboard sensors |
| FurMark 2 | 2.10.2 | GPU load |
| Cinebench R23 | R23 | CPU load |

## Online version

`build-online.ps1` builds `dist\cooling-test-online.zip` (about 30 KB, scripts only) that can be sent to
anyone. On the recipient's PC it downloads the tools to `%TEMP%`, runs the test, packs the results into a zip
to send back, and removes the tools and the PawnIO driver afterwards.

## Sensor driver

LibreHardwareMonitor 0.9.x dropped WinRing0 because Defender flags it as a vulnerable driver.
The toolkit uses PawnIO instead (Microsoft-signed). If PawnIO is not installed, it is installed before the
test and removed afterwards; a marker file lets `cleanup.bat` finish the cleanup if the window was closed.
GPU sensors (NVAPI / ADL) work without the driver.
