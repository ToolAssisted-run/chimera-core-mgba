# chimera-core-mgba: mGBA (Game Boy Advance, Game Boy, Game Boy Color) in
# miniBox's sandbox, as a Chimera core.
#
# Native reference build (run-native + run-wbx under the build directory):
#     meson setup build/meson-native -Dminibox_dir=<miniBox> && ninja -C build/meson-native
# Guest (core.wbx) build via the cross file waterbox/setup-guest.sh writes
# (needs miniBox's guest toolchain, build/meson-cpp):
#     sh waterbox/setup-guest.sh -m <miniBox> && ninja -C build/meson-guest core.wbx
#
# The files are the ones mGBA's own CMakeLists.txt puts in its libretro core
# (CORE_SRC): the ARM7TDMI and SM83 processors, the Game Boy Advance and
# Game Boy machines, mGBA's core and utility code, its file layer over memory
# and file descriptors, and inih. The defines are that core's too:
# no threads (DISABLE_THREADING), no frontend (MGBA_STANDALONE), the small
# core (MINIMAL_CORE=2: no debugger, no video log, no scripting), and the
# picture in 32-bit colour. Both flavours compile the SAME sources; only
# emulibc.h differs (waterbox/native-shim for the reference).
project('chimera-core-mgba', ['c'],
  default_options: ['c_std=gnu11', 'optimization=2', 'debug=false', 'warning_level=0'])

mg = 'extern/mgba'

# the submodule pin is upstream as it is; the patches are laid over it
# (waterbox/apply-patches.sh does nothing to a tree that has them)
run_command(files('waterbox/apply-patches.sh'), check: true)

mb = get_option('minibox_dir')
if mb == ''
  mb_candidate = meson.current_source_dir() / '../chimera/extern/chimera-common-minibox'
  if import('fs').is_dir(mb_candidate)
    mb = mb_candidate
  else
    error('pass -Dminibox_dir=<miniBox checkout> (or keep one at ../chimera/extern/chimera-common-minibox)')
  endif
endif

defs = ['-DM_CORE_GBA', '-DM_CORE_GB', '-DDISABLE_THREADING', '-DMGBA_STANDALONE',
  '-DMINIMAL_CORE=2', '-DENABLE_VFS', '-DENABLE_VFS_FD', '-D_GNU_SOURCE', '-DHAVE_LOCALE', '-DHAVE_LOCALTIME_R', '-DNDEBUG']
# one answer from a floating-point expression on every machine (no fused
# multiply-adds)
flags = ['-fwrapv', '-fno-strict-aliasing', '-ffp-contract=off']
add_project_arguments(defs + flags, language: ['c'])

inc = include_directories('waterbox', mg / 'include', mg / 'src')

core_sources = files(
  'waterbox/mgba-core.c',
  'waterbox/version.c',
  # the ARM7TDMI
  mg / 'src/arm/arm.c',
  mg / 'src/arm/decoder-arm.c',
  mg / 'src/arm/decoder.c',
  mg / 'src/arm/decoder-thumb.c',
  mg / 'src/arm/isa-arm.c',
  mg / 'src/arm/isa-thumb.c',
  # the SM83 (the Game Boy's processor)
  mg / 'src/sm83/decoder.c',
  mg / 'src/sm83/isa-sm83.c',
  mg / 'src/sm83/sm83.c',
  # mGBA's core
  mg / 'src/core/bitmap-cache.c',
  mg / 'src/core/cache-set.c',
  mg / 'src/core/cheats.c',
  mg / 'src/core/config.c',
  mg / 'src/core/core.c',
  mg / 'src/core/directories.c',
  mg / 'src/core/input.c',
  mg / 'src/core/interface.c',
  mg / 'src/core/lockstep.c',
  mg / 'src/core/log.c',
  mg / 'src/core/map-cache.c',
  mg / 'src/core/mem-search.c',
  mg / 'src/core/rewind.c',
  mg / 'src/core/serialize.c',
  mg / 'src/core/sync.c',
  mg / 'src/core/thread.c',
  mg / 'src/core/tile-cache.c',
  mg / 'src/core/timing.c',
  # the Game Boy Advance (its sound chip is the Game Boy's, src/gb/audio.c)
  mg / 'src/gba/audio.c',
  mg / 'src/gba/bios.c',
  mg / 'src/gba/cart/ereader.c',
  mg / 'src/gba/cart/gpio.c',
  mg / 'src/gba/cart/matrix.c',
  mg / 'src/gba/cart/unlicensed.c',
  mg / 'src/gba/cart/vfame.c',
  mg / 'src/gba/cheats.c',
  mg / 'src/gba/cheats/codebreaker.c',
  mg / 'src/gba/cheats/gameshark.c',
  mg / 'src/gba/cheats/parv3.c',
  mg / 'src/gba/core.c',
  mg / 'src/gba/dma.c',
  mg / 'src/gba/gba.c',
  mg / 'src/gba/hle-bios.c',
  mg / 'src/gba/input.c',
  mg / 'src/gba/io.c',
  mg / 'src/gba/memory.c',
  mg / 'src/gba/overrides.c',
  mg / 'src/gba/renderers/cache-set.c',
  mg / 'src/gba/renderers/common.c',
  mg / 'src/gba/renderers/software-bg.c',
  mg / 'src/gba/renderers/software-mode0.c',
  mg / 'src/gba/renderers/software-obj.c',
  mg / 'src/gba/renderers/video-software.c',
  mg / 'src/gba/savedata.c',
  mg / 'src/gba/serialize.c',
  mg / 'src/gba/sharkport.c',
  mg / 'src/gba/sio.c',
  mg / 'src/gba/sio/gbp.c',
  mg / 'src/gba/timer.c',
  mg / 'src/gba/video.c',
  # the Game Boy
  mg / 'src/gb/audio.c',
  mg / 'src/gb/cheats.c',
  mg / 'src/gb/core.c',
  mg / 'src/gb/gb.c',
  mg / 'src/gb/input.c',
  mg / 'src/gb/io.c',
  mg / 'src/gb/mbc.c',
  mg / 'src/gb/mbc/huc-3.c',
  mg / 'src/gb/mbc/licensed.c',
  mg / 'src/gb/mbc/mbc.c',
  mg / 'src/gb/mbc/pocket-cam.c',
  mg / 'src/gb/mbc/tama5.c',
  mg / 'src/gb/mbc/unlicensed.c',
  mg / 'src/gb/memory.c',
  mg / 'src/gb/overrides.c',
  mg / 'src/gb/serialize.c',
  mg / 'src/gb/renderers/cache-set.c',
  mg / 'src/gb/renderers/software.c',
  mg / 'src/gb/sio.c',
  mg / 'src/gb/timer.c',
  mg / 'src/gb/video.c',
  # utilities, and mGBA's file layer over memory and file descriptors
  mg / 'src/util/circle-buffer.c',
  mg / 'src/util/configuration.c',
  mg / 'src/util/crc32.c',
  mg / 'src/util/formatting.c',
  mg / 'src/util/gbk-table.c',
  mg / 'src/util/hash.c',
  mg / 'src/util/md5.c',
  mg / 'src/util/sha1.c',
  mg / 'src/util/string.c',
  mg / 'src/util/table.c',
  mg / 'src/util/vector.c',
  mg / 'src/util/vfs.c',
  mg / 'src/util/audio-buffer.c',
  mg / 'src/util/audio-resampler.c',
  mg / 'src/util/convolve.c',
  mg / 'src/util/elf-read.c',
  mg / 'src/util/geometry.c',
  mg / 'src/util/image.c',
  mg / 'src/util/image/export.c',
  mg / 'src/util/image/font.c',
  mg / 'src/util/image/png-io.c',
  mg / 'src/util/interpolator.c',
  mg / 'src/util/patch.c',
  mg / 'src/util/patch-fast.c',
  mg / 'src/util/patch-ips.c',
  mg / 'src/util/patch-ups.c',
  mg / 'src/util/ring-fifo.c',
  mg / 'src/util/sfo.c',
  mg / 'src/util/text-codec.c',
  mg / 'src/util/vfs/vfs-mem.c',
  mg / 'src/util/vfs/vfs-fifo.c',
  mg / 'src/util/vfs/vfs-fd.c',
  mg / 'src/platform/posix/memory.c',
  # third-party code mGBA carries
  mg / 'src/third-party/inih/ini.c',
)

if meson.is_cross_build()
  # ---- the guest: core.wbx --------------------------------------------------
  # miniBox's musl arrives through the cross file.
  mbdir = meson.get_external_property('minibox_dir')
  mbuild = meson.get_external_property('minibox_build')
  sr = meson.get_external_property('guest_sysroot')

  executable('core', core_sources,
    name_suffix: 'wbx',
    include_directories: inc,
    link_args: [
      '-static', '-no-pie',
      '-Wl,--eh-frame-hdr', '-Wl,-O2', '-Wl,--no-relax', '-Wl,-z,stack-size=8388608',
      '-T', mbdir / 'source/guest/linkscript.T',
      mbuild / 'source/guest/emulibc.c.o',
      '-L' + sr / 'lib', '-lgcc', '-lc', '-lm'])
else
  # ---- the native reference -------------------------------------------------
  m = meson.get_compiler('c').find_library('m', required: false)
  executable('run-native', core_sources + files('waterbox/run-native.c'),
    include_directories: [include_directories('waterbox/native-shim'), inc],
    c_args: ['-I' + mb / 'source/guest/include', '-I' + mb / 'extern/jsmn'],
    dependencies: [m])

  mbhost = mb / 'build/meson-linux/source/host'
  executable('run-wbx', files('waterbox/run-wbx.c'),
    c_args: ['-I' + mb / 'source/host'],
    link_args: [mbhost / 'libminiboxhost.so'],
    build_rpath: mbhost)
endif
