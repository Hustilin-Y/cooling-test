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
   makes runs comparable even if the room got warmer or colder. The report warns when the runs used different settings,
   or when a phase or a key sensor is missing from one of them.

Ctrl+C stops the test safely: the load is closed and everything recorded so far is kept and summarized.

## Overheating protection

The test checks temperatures once per second and stops the load by itself when:

- a limit holds for 5 seconds. Defaults: CPU 100 °C, GPU Core 90 °C, Hot Spot 110 °C, GPU memory 110 °C;
- the temperature of the part under load is missing for 5 seconds;
- all readings of that part stay identical for 30 seconds (frozen sensors).

The remaining phases are then skipped, the reason goes to `summary.txt`, and the exit code is 1.
Change the limits with `-MaxCpuTemp`, `-MaxGpuTemp`, `-MaxHotSpotTemp` and `-MaxGpuMemTemp`.
A laptop that normally runs at 100 °C will stop at the default CPU limit.

If the CPU or GPU temperature cannot be read from the start (for example, without admin rights), the script asks
before running that load. With `-NoPause` it skips the phase. Use `-AllowNoSensor` to allow it in advance.

FurMark and Cinebench are tied to the test process: closing the window or killing the process closes them too.
The PawnIO driver stays in that case. `cleanup.bat` or the next run removes it.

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
| `fan-tune.ps1` | set a motherboard fan speed by hand (run as administrator) |

`fan-tune.ps1 -Fan 1` shows the CPU temperature and does not go below 20 % unless `-MinDuty` allows it. The board
takes control back on exit, Ctrl+C, closing the window, CPU at 80 °C (`-MaxCpuTemp`) or a lost CPU temperature.
If you kill the process from Task Manager, reboot to give control back.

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

Before every run the kit checks the tool files against `lib\tool-hashes.txt` and refuses to start a tool that is
changed, incomplete or has an extra DLL. Run `setup-tools.bat` again to repair it.

## Online version

`build-online.ps1` builds `dist\cooling-test-online.zip` (about 30 KB, scripts only) that can be sent to
anyone. On the recipient's PC it downloads the tools to `%ProgramData%\cooling-test-tools`
(closed to everyone but administrators), runs the test, packs the results into a zip
to send back, and removes the tools and the PawnIO driver afterwards.
The zip holds the PC name and the hardware list. The Windows account name is removed from the log.

## Tests

`tests\run-tests.ps1` checks the math, the thermal guard and the comparison on prepared data. It does not start any
load, driver or fan control and needs no admin rights.

## Sensor driver

LibreHardwareMonitor 0.9.x dropped WinRing0 because Defender flags it as a vulnerable driver.
The toolkit uses PawnIO instead (Microsoft-signed). If PawnIO is not installed, it is installed before the
test and removed afterwards; a marker file lets `cleanup.bat` finish the cleanup if the window was closed.
GPU sensors (NVAPI / ADL) work without the driver.
