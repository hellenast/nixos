{ ... }:

# The CPU scheduler: scx_lavd, a sched_ext scheduler, instead of the
# kernel's own. sched_ext (kernel 6.12 and newer) lets a scheduler run as
# a BPF program loaded from user space. LAVD is built for interactive
# work, games above all: it finds the tasks a frame or a keypress waits
# on and runs those first, which evens out frame times under load (a
# build running behind a game, say).
#
# scx_loader starts it at boot and can switch it at runtime: `scxctl get`
# says what's running, `scxctl switch -m gaming` (or powersave,
# lowlatency, auto) changes its mode until the next boot, and `scxctl
# stop` hands scheduling back to the kernel. That is also what happens by
# itself if the scheduler crashes or stalls: the kernel takes over again,
# nothing freezes.
{
  services.scx-loader = {
    enable = true;
    config = {
      default_sched = "scx_lavd";
      # LAVD's autopilot: it picks its own power mode from how busy the
      # machine is, saving power when idle (the laptops' batteries) and
      # going for performance under load.
      default_mode = "Auto";
    };
  };
}
