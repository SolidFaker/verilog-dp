# UVM verification environment

Standard UVM layout. One class per file; each layer is its own package.

```text
tb/uvm/
  interfaces/
    dp_vga_video_if.sv         VGA timing input (hsync/vsync/de/pix_cnt/pixel)
    dp_axis_video_if.sv        AXI4-Stream output (tuser=SOF, tlast=EOL)
    dp_link_status_if.sv       HPD/link/training/EDID status + runtime caps
  common/
    dp_uvm_pkg.sv              dp_uvm_base_test, dp_uvm_scoreboard, dp_env_cfg
  agents/
    vga/
      dp_vga_frame_item.sv
      dp_vga_driver.sv         continuous VGA timing/pixel source
      dp_vga_monitor.sv        line-based input monitor
      dp_vga_agent.sv
      dp_vga_pkg.sv
    axis_video/
      dp_axis_line_monitor.sv  line-based AXIS output monitor
      dp_axis_ready_driver.sv  output tready/backpressure
      dp_axis_video_sink_agent.sv monitor+ready driver (output)
      dp_axis_video_pkg.sv
    link/
      dp_link_item.sv
      dp_link_monitor.sv       passive HPD/link/EDID monitor
      dp_link_agent.sv
      dp_link_pkg.sv
  env/
    dp_top_scoreboard.sv       input vs output line (pixels/SOF/count)
    dp_top_coverage.sv         line + link functional coverage
    dp_top_env.sv              builds/connects agents, scoreboard, coverage
    dp_env_pkg.sv
  sequences/
    dp_vga_frame_seq.sv        request N complete VGA frames
    dp_sequences_pkg.sv
  tests/
    dp_base_test.sv            config/vif/env setup + link/EDID wait
    dp_smoke_test.sv ...       tests selected by +UVM_TESTNAME
    dp_tests_pkg.sv
  top/
    tb_dp_loopback_top.sv interfaces + DUT + run_test only
    tests.list            UVM test names for the regression runner
```

## Rules

- Tests are selected by `+UVM_TESTNAME`; do not encode test scenarios in the
  Makefile. The Makefile only builds and invokes `simv`.
- Randomization lives in UVM: `dp_env_cfg::randomize()` in the test `build_phase`;
  the VGA driver generates the continuous pixel stream from the randomized cfg.
- Video input is VGA timing (640x480 default) with one pixel per `ce`; DE is
  continuous during active video. The input FIFO absorbs DP packing stalls.
- Drivers drive only their interface; monitors only observe and publish through
  `uvm_analysis_port`; scoreboards/coverage consume analysis ports.
- The environment never creates sequences; tests do.
- Interfaces are compiled before packages; package compile order is
  common → agents → env → sequences → tests → top.

## Run

```bash
make run TEST=dp_random_test
make run TEST=dp_random_test DUMP=1   # FSDB: build/uvm_top/wave.fsdb
make wave TEST=dp_smoke_test          # run + open FSDB in Verdi
make test
make cov
```
