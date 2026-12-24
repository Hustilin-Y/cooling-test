# Changelog

## Unreleased

### Added

- Thermal guard: the test stops the load when a temperature limit holds for 5 s, when the temperature of the
  loaded part is lost for 5 s, or when its readings are frozen for 30 s. Limits: `-MaxCpuTemp`, `-MaxGpuTemp`,
  `-MaxHotSpotTemp`, `-MaxGpuMemTemp`.
- `-AllowNoSensor`: run a load phase even if its temperature cannot be read.
- FurMark and Cinebench are tied to the test process: they close when the window is closed or PowerShell is killed.
- `fan-tune.ps1`: shows the CPU temperature, gives control back to the board on closing the window, at
  `-MaxCpuTemp` (80 C) and when the CPU temperature is lost.
- `compare` warns about different phase lengths and averaging windows, phases and key sensors missing from one run,
  and phases that ended with a note. Missing phases stay visible in the report.

- Tool files are checked against `lib/tool-hashes.txt` before every run: changed, incomplete or extra code files
  stop the tool from starting.
- A phase where the load never went above 50 % is marked `no-load`.
- `tests/run-tests.ps1`.

### Changed

- The online version keeps its tools in `%ProgramData%\cooling-test-tools`, closed to non-administrators, instead of `%TEMP%`.
- The PawnIO marker is separate for every PC, and cleanup leaves driver packages of other programs alone.
- `run.log` no longer contains the Windows account name.
- Durations, the averaging window and `-RoomTemp` are validated at the start.
- `fan-tune.ps1` does not go below 20 % duty unless `-MinDuty` allows it.
- A load phase without a temperature sensor now needs consent. With `-NoPause` it is skipped.
- A sensor whose device failed to update is logged as empty instead of repeating the last value.

### Fixed

- The test and `check-sensors` no longer fail on a PC where no GPU is detected.
- `compare` no longer reports a different GPU load when the FurMark window size was not detected in one run,
  and explains what is missing when there are fewer than two runs.
- Cinebench stopped by timeout is marked `aborted` instead of `ok`.
- An interrupted phase shows its real duration instead of 0 s.
- Labels with square brackets no longer break the run, and a kit path with them is refused with a clear message.
- An error message from `pnputil` or `sc` no longer interrupts the driver removal.
- Online: the tools are removed after Ctrl+C during preparation and when the path has an apostrophe, and TLS 1.2 is on
  before the first connection.
