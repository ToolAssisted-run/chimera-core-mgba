/* mgba-core.c - mGBA as a Chimera core: the functions Chimera calls.
 *
 * The machine is mGBA's own (extern/mgba, a commit of its master branch): its Game Boy
 * Advance and its Game Boy, Game Boy Color and Super Game Boy, the same
 * code mGBA's own programs run. Those programs (a Qt window, an SDL one,
 * the libretro core) are not built; this file takes their place inside the
 * sandbox. It loads the game, the BIOS or boot ROM and the saved data, gives
 * the machine the controls and the cartridge's sensors, runs it to the end of
 * a picture, and hands Chimera the picture and the sound.
 *
 * SPDX-License-Identifier: MIT
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#include <emulibc.h>
#include <waterbox_settings.h>
#include <waterbox_slots.h>

#include <mgba-util/audio-buffer.h>
#include <mgba/core/core.h>
#include <mgba/core/log.h>
#include <mgba/gb/core.h>
#include <mgba/gba/core.h>
#include <mgba/internal/arm/arm.h>
#include <mgba/internal/gb/gb.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/sm83/sm83.h>
#include <mgba-util/vfs.h>

/* this core's windows in Chimera's Emulator menu: miniBox's ready-made Export
 * Save Data and CPU Registers, built on the exports below (Chimera has no
 * tool of its own for a core, Chimera issue 610) */
#define WBX_WINDOWS_IMPLEMENTATION
#include <waterbox_windows.h>

/* ---- the computer's clock -------------------------------------------------
 * mGBA asks its clock source for the time (a Game Boy Advance cartridge's
 * clock, a Game Boy MBC3's or HuC3's); the core gives it one that starts at
 * the project's date and counts the machine's own frames (clock_now, below),
 * and goes on counting through Power. Where mGBA would fall back on the computer's clock instead (a
 * clock read with no source, the date it stamps into its own savestates,
 * which Chimera does not use), the answer must still be the same on every
 * run: time() is the C library's, and this one is found first. */
static int64_t g_clockStart;
static uint64_t g_frameCount;
static struct mCore *g_core;
time_t time(time_t *t)
{
	if (t)
		*t = (time_t)g_clockStart;
	return (time_t)g_clockStart;
}

/* the clock's time: Clock start, and the whole seconds of the frames the
 * machine has run since Init (a frame is frameCycles of frequency cycles) */
static time_t clock_now(struct mRTCSource *source)
{
	(void)source;
	if (!g_core)
		return (time_t)g_clockStart;
	const uint64_t cycles = g_frameCount * (uint64_t)g_core->frameCycles(g_core);
	return (time_t)(g_clockStart + (int64_t)(cycles / (uint64_t)g_core->frequency(g_core)));
}
static struct mRTCSource g_clock = { .unixTime = clock_now };

/* ---- what went wrong, for Chimera to show ----------------------------------
 * A text a person reads is a key of languages/en.json, each of its arguments
 * after a TEXT_ARG (chimera docs/translations.md). */
#define TEXT_ARG "\x1f"
static char g_loadError[512];

/* ---- mGBA's log ------------------------------------------------------------
 * With no logger mGBA prints its messages on standard output; this one keeps
 * them, so the runners' output stays theirs. */
static void log_nothing(struct mLogger *logger, int category, enum mLogLevel level, const char *format, va_list args)
{
	(void)logger; (void)category; (void)level; (void)format; (void)args;
}
static struct mLogger g_logger = { .log = log_nothing };

/* ---- the machine -------------------------------------------------------------
 * The machines, as the Model setting names them: the Game Boy Advance runs
 * .gba games; the others run Game Boy and Game Boy Color games on mGBA's
 * Game Boy, as one of its models: the Game Boy (DMG), the Game Boy Pocket
 * (MGB), the Game Boy Color (CGB), a Game Boy Advance in its Game Boy mode
 * (AGB), the Super Game Boy (SGB) and the Super Game Boy 2 (SGB2). */
enum Model { kGba, kGb, kMgb, kGbc, kAgb, kSgb, kSgb2 };
static enum Model g_model;
static char g_gameName[256];
static void *g_romData, *g_biosData;

static bool is_gba(void) { return g_model == kGba; }

/* ---- the picture -------------------------------------------------------------
 * mGBA draws into a buffer in 32-bit colour, red in the low byte. Chimera
 * reads BGRA: the finished picture is copied out with red and blue swapped.
 * The widest is the Super Game Boy's, 256 by 224 with its border; the Game
 * Boy Advance's is 240 by 160 and the Game Boy's 160 by 144.
 *
 * The picture handed to Chimera and the drawing switch are in no state
 * (ECL_INVISIBLE). A frame run without drawing, as a Turbo seek runs it,
 * leaves the picture as it was, so a state stored after one held the last
 * picture drawn and was not the same bytes as one stored after the same
 * frames drawn (Chimera's --check-turbo-states). Nothing reads the picture
 * back: every frame drawn copies it whole from mGBA's own buffer, g_draw,
 * which mGBA draws into on every frame and which stays in the state. */
enum { kStride = 256, kMaxHeight = 224 };
static uint32_t g_draw[kStride * kMaxHeight];
ECL_INVISIBLE static uint32_t g_picture[kStride * kMaxHeight];
static unsigned g_width, g_height;
ECL_INVISIBLE static bool g_render = true;
static bool g_rumbleShow;
static bool g_rumbleOn, g_rumbleFrame;   /* the motor now, and whether it ran this frame */

/* The rumble icon, drawn over the picture's top right corner on a frame in
 * which the cartridge's motor ran, with the Rumble setting on: a small
 * console between two pairs of shaking lines, white with a black edge. It
 * is drawn into the picture Chimera reads only, never into mGBA's. */
static const char *const kRumbleIcon[] = {
	"................",
	".#...######...#.",
	"#.#..#WWWW#..#.#",
	"#.#..#W##W#..#.#",
	"#.#..#WWWW#..#.#",
	"#.#..#WWWW#..#.#",
	"#.#..#W#WW#..#.#",
	".#...#WWWW#...#.",
	".....######.....",
	"................",
};
enum { kIconW = 16, kIconH = 10 };
static void draw_rumble(void)
{
	if (g_width < kIconW + 2 || g_height < kIconH + 2)
		return;
	const unsigned x0 = g_width - kIconW - 1, y0 = 1;
	for (unsigned y = 0; y < kIconH; y++)
		for (unsigned x = 0; x < kIconW; x++)
		{
			const char c = kRumbleIcon[y][x];
			if (c == '.')
				continue;
			g_picture[(y0 + y) * g_width + x0 + x] = c == 'W' ? 0xFFFFFFFFu : 0xFF000000u;
		}
}

static void show(void)
{
	unsigned w = 0, h = 0;
	g_core->currentVideoSize(g_core, &w, &h);
	if (w > kStride) w = kStride;
	if (h > kMaxHeight) h = kMaxHeight;
	g_width = w;
	g_height = h;
	if (!g_render)
		return;
	for (unsigned y = 0; y < h; y++)
	{
		const uint32_t *in = g_draw + y * kStride;
		uint32_t *out = g_picture + y * w;
		for (unsigned x = 0; x < w; x++)
		{
			const uint32_t c = in[x];
			out[x] = 0xFF000000u | ((c & 0xFFu) << 16) | (c & 0xFF00u) | ((c >> 16) & 0xFFu);
		}
	}
	if (g_rumbleShow && g_rumbleFrame)
		draw_rumble();
}

/* ---- the sound ---------------------------------------------------------------
 * mGBA hands over the console's sound at the console's own rate: the Game
 * Boy's 131,072 samples a second, the Game Boy Advance's 32,768 (65,536,
 * 131,072 or 262,144 when a game sets a finer resolution in SOUNDBIAS). The
 * core brings every one of these down to 32,768 by averaging each run of
 * 1, 2, 4 or 8 samples, carried from one frame to the next: whole numbers
 * only, so every computer gives the same samples. That is 548.625 a frame on
 * both consoles (their clocks divide exactly: 16,777,216 / 512 and
 * 4,194,304 / 128). */
enum { kAudioRate = 32768, kAudioBuffer = 0x4000, kMaxAudio = 2048, kTake = 4096 };
static int16_t g_audio[kMaxAudio * 2];
static int g_audioFrames;
static int16_t g_take[kTake * 2];
static int32_t g_sumL, g_sumR;
static unsigned g_sumCount, g_sumOf;

static void take_sound(void)
{
	struct mAudioBuffer *buffer = g_core->getAudioBuffer(g_core);
	unsigned of = g_core->audioSampleRate(g_core) / kAudioRate;
	if (of < 1)
		of = 1;
	if (of != g_sumOf)
	{
		g_sumOf = of;
		g_sumL = g_sumR = 0;
		g_sumCount = 0;
	}
	g_audioFrames = 0;
	size_t n;
	while ((n = mAudioBufferRead(buffer, g_take, kTake)) > 0)
		for (size_t i = 0; i < n; i++)
		{
			g_sumL += g_take[i * 2];
			g_sumR += g_take[i * 2 + 1];
			if (++g_sumCount < of)
				continue;
			if (g_audioFrames < kMaxAudio)
			{
				g_audio[g_audioFrames * 2] = (int16_t)(g_sumL / (int32_t)of);
				g_audio[g_audioFrames * 2 + 1] = (int16_t)(g_sumR / (int32_t)of);
				g_audioFrames++;
			}
			g_sumL = g_sumR = 0;
			g_sumCount = 0;
		}
}

/* ---- the controls ------------------------------------------------------------
 * The Game Boy Advance's ten buttons, the Game Boy's eight, and Power, which
 * starts the console again from power-on. mGBA's own bits for them: A 0,
 * B 1, Select 2, Start 3, Right 4, Left 5, Up 6, Down 7, R 8, L 9. */
enum { kGbaButtons = 10, kGbButtons = 8 };
static const char *const kButtonNames[kGbaButtons] = {
	"P1 Up", "P1 Down", "P1 Left", "P1 Right", "P1 Start", "P1 Select", "P1 B", "P1 A", "P1 L", "P1 R",
};
static const int kButtonBits[kGbaButtons] = { 6, 7, 5, 4, 3, 2, 1, 0, 9, 8 };
enum { kMaxButtons = kGbaButtons + 1 };
static int g_buttonCount;   /* the pad's, then Power */
static bool g_held[kMaxButtons];
static bool g_powerWasHeld;
static int g_inputReads;
static bool g_inputRead;

/* The cartridge's sensors, as axes: a tilt sensor's two (Yoshi's Universal
 * Gravitation, Koro Koro Puzzle, a Game Boy MBC7 cartridge such as Kirby
 * Tilt 'n' Tumble), a gyro sensor's turn (WarioWare: Twisted!), and the light
 * on a solar sensor (the Boktai games). An axis is live only when the
 * cartridge has the sensor. A tilt or turn is -32768 to 32767, level is 0;
 * the light is 0 (dark) to 255 (bright sunlight). */
enum { kTiltX, kTiltY, kGyroZ, kLight, kGbaAxes = 4, kGbAxes = 2 };
static const char *const kAxisNames[kGbaAxes] = { "P1 Tilt X", "P1 Tilt Y", "P1 Gyro Z", "P1 Light Level" };
static int32_t g_axis[kGbaAxes];
static int g_axisCount;

/* Chimera's function to call at each read of the buttons, so a Lua script's
 * event.oninputpoll runs there (chimera#344). It is the same callback slot in
 * every session and no savestate carries it. */
ECL_INVISIBLE static uintptr_t (*g_inputPoll)(uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t);
ECL_EXPORT void SetInputPollCallback(uint64_t fn)
{
	g_inputPoll = (uintptr_t (*)(uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t))(uintptr_t)fn;
}

/* mGBA calls this when the program reads the keypad register (KEYINPUT on
 * the Game Boy Advance, JOYP on the Game Boy): a frame without one is a lag
 * frame. */
static void keys_read(void *context)
{
	(void)context;
	g_inputReads++;
	if (g_inputPoll)
		g_inputPoll(0, 0, 0, 0, 0, 0);
}

static void sample_nothing(struct mRotationSource *s) { (void)s; }
static int32_t tilt_x(struct mRotationSource *s) { (void)s; return (int32_t)((uint32_t)g_axis[kTiltX] << 16); }
static int32_t tilt_y(struct mRotationSource *s) { (void)s; return (int32_t)((uint32_t)g_axis[kTiltY] << 16); }
static int32_t gyro_z(struct mRotationSource *s) { (void)s; return (int32_t)((uint32_t)g_axis[kGyroZ] << 16); }
static struct mRotationSource g_rotation = {
	.sample = sample_nothing, .readTiltX = tilt_x, .readTiltY = tilt_y, .readGyroZ = gyro_z,
};
/* mGBA's light sensor counts up to the value it is given: a smaller one is
 * more light, as mGBA's own window gives it (0xFF minus the level) */
static void lux_sample(struct GBALuminanceSource *s) { (void)s; }
static uint8_t lux_read(struct GBALuminanceSource *s) { (void)s; return (uint8_t)(0xFF - g_axis[kLight]); }
static struct GBALuminanceSource g_lux = { .sample = lux_sample, .readLuminance = lux_read };
/* The rumble motor (Drill Dozer, WarioWare: Twisted!, Pokemon Pinball): the
 * core notes whether it ran during a frame. Nothing of the machine reads
 * this back; with the Rumble setting on, the picture shows it (draw_rumble). */
static void rumble_reset(struct mRumble *r, bool on) { (void)r; g_rumbleOn = on; g_rumbleFrame |= on; }
static void rumble_set(struct mRumble *r, bool on, uint32_t since) { (void)r; (void)since; g_rumbleOn = on; g_rumbleFrame |= on; }
static void rumble_integrate(struct mRumble *r, uint32_t period) { (void)r; (void)period; }
static struct mRumble g_rumble = { .reset = rumble_reset, .setRumble = rumble_set, .integrate = rumble_integrate };

/* ---- files and settings ------------------------------------------------------ */
static void *read_file(const char *name, long *size)
{
	FILE *f = fopen(name, "rb");
	if (!f)
		return NULL;
	fseek(f, 0, SEEK_END);
	long n = ftell(f);
	fseek(f, 0, SEEK_SET);
	void *data = n > 0 ? malloc((size_t)n) : NULL;
	if (data && fread(data, 1, (size_t)n, f) != (size_t)n)
	{
		free(data);
		data = NULL;
	}
	fclose(f);
	*size = n;
	return data;
}

static bool ends_with(const char *s, const char *suffix)
{
	const size_t n = strlen(s), m = strlen(suffix);
	return n >= m && !strcasecmp(s + n - m, suffix);
}

static bool model_named(const char *v, enum Model *out)
{
	if (!strcmp(v, "GBA")) *out = kGba;
	else if (!strcmp(v, "GB")) *out = kGb;
	else if (!strcmp(v, "GBC")) *out = kGbc;
	else if (!strcmp(v, "SGB")) *out = kSgb;
	else if (!strcmp(v, "MGB")) *out = kMgb;
	else if (!strcmp(v, "AGB")) *out = kAgb;
	else if (!strcmp(v, "SGB2")) *out = kSgb2;
	else return false;
	return true;
}

/* The BIOS or boot ROM of each machine: its name in the sandbox (the id of
 * its firmware entry), its size, and mGBA's name for the Game Boy model. */
static const struct { const char *file; long size; const char *gbModel; } kMachine[] = {
	[kGba] = { "gba_bios.bin", 16384, NULL },
	[kGb] = { "gb_bios.bin", 256, "DMG" },
	[kGbc] = { "gbc_bios.bin", 2304, "CGB" },
	[kSgb] = { "sgb_bios.bin", 256, "SGB" },
	[kMgb] = { "mgb_bios.bin", 256, "MGB" },
	[kAgb] = { "agb_bios.bin", 2304, "AGB" },
	[kSgb2] = { "sgb2_bios.bin", 256, "SGB2" },
};

/* ---- Chimera's calls ----------------------------------------------------------- */
ECL_EXPORT const char *GetLoadError(void) { return g_loadError; }
ECL_EXPORT const char *DescribeDips(void) { return ""; }

/* For the New Project window, before the machine is built: the machine the
 * game's own header asks for. A Game Boy Advance game is one; a Game Boy game
 * whose header says it works on the Game Boy Color (byte 0x143, 0x80 or
 * 0xC0) is run on the Game Boy Color, as mGBA itself would choose; any other
 * on the Game Boy. */
static char g_suggestion[256];
ECL_EXPORT const char *SuggestSettings(void)
{
	char name[256] = "";
	const char *model = NULL;
	if (wbx_slot_count("game") > 0 && wbx_slot_name("game", 0, name, sizeof name))
	{
		FILE *f = fopen(name, "rb");
		uint8_t head[0x150];
		const size_t got = f ? fread(head, 1, sizeof head, f) : 0;
		if (f)
			fclose(f);
		if (ends_with(name, ".gba"))
			model = "GBA";
		else if (got > 0x143)
			model = head[0x143] & 0x80 ? "GBC" : "GB";
	}
	if (model)
		snprintf(g_suggestion, sizeof g_suggestion,
			"{\"values\":{\"model\":\"%s\"},\"note\":\"suggest.model\",\"firmware\":[]}", model);
	else
		snprintf(g_suggestion, sizeof g_suggestion, "{\"values\":{},\"note\":\"\",\"firmware\":[]}");
	return g_suggestion;
}

ECL_EXPORT int Init(void)
{
	g_loadError[0] = '\0';
	mLogSetDefaultLogger(&g_logger);

	/* the game: the project's, or a game opened with no project, mounted
	 * under its own name */
	g_gameName[0] = '\0';
	if (wbx_slot_count("game") > 0)
		wbx_slot_name("game", 0, g_gameName, sizeof g_gameName);
	else
	{
		FILE *f = fopen("rom.name", "rb");
		if (f)
		{
			size_t got = fread(g_gameName, 1, sizeof g_gameName - 1, f);
			g_gameName[got] = '\0';
			fclose(f);
		}
	}
	if (!g_gameName[0])
	{
		snprintf(g_loadError, sizeof g_loadError, "error.no_file");
		return 0;
	}

	/* the machine: the Model setting's, or with none (the test runners need
	 * not give one) the game file's kind */
	char v[16] = "";
	wbx_setting_str("model", v, sizeof v);
	if (!model_named(v, &g_model))
		g_model = ends_with(g_gameName, ".gba") ? kGba : ends_with(g_gameName, ".gbc") ? kGbc : kGb;
	char bios[8] = "on";
	wbx_setting_str("bios", bios, sizeof bios);
	const bool useBios = strcmp(bios, "off") != 0;
	/* the cartridge's clock starts at this date (seconds since 1970, UTC) */
	g_clockStart = wbx_setting_long("clockStart", 946684800L);

	long size = 0;
	g_romData = read_file(g_gameName, &size);
	if (!g_romData)
	{
		snprintf(g_loadError, sizeof g_loadError, "error.not_read" TEXT_ARG "%s", g_gameName);
		return 0;
	}
	struct VFile *rom = VFileFromMemory(g_romData, (size_t)size);
	g_core = is_gba() ? GBACoreCreate() : GBCoreCreate();
	if (!g_core || !rom || !g_core->isROM(rom))
	{
		snprintf(g_loadError, sizeof g_loadError, "%s" TEXT_ARG "%s",
			is_gba() ? "error.not_gba" : "error.not_gb", g_gameName);
		return 0;
	}
	mCoreInitConfig(g_core, NULL);
	if (!g_core->init(g_core))
	{
		snprintf(g_loadError, sizeof g_loadError, "error.not_loaded" TEXT_ARG "%s", g_gameName);
		return 0;
	}

	/* mGBA's options. Idle loops: with the setting off (the default) the
	 * processor runs every cycle of a game's waiting loops, as the console
	 * does; on, mGBA looks for them and skips them (its own default,
	 * "detect"). Opposite directions: allowed (the default), both of Left
	 * and Right, or Up and Down, reach the game as they are held; blocked,
	 * mGBA lets neither of a pair through while both are held. For the Game
	 * Boy models, the model chosen whatever the cartridge's header says, and
	 * the Super Game Boy's border. */
	struct mCoreConfig *config = &g_core->config;
	char idle[8] = "off", opposite[12] = "allowed";
	wbx_setting_str("idleLoops", idle, sizeof idle);
	wbx_setting_str("opposingDirections", opposite, sizeof opposite);
	mCoreConfigSetDefaultValue(config, "idleOptimization", strcmp(idle, "on") ? "ignore" : "detect");
	/* the sound at full volume: mGBA's own programs set this from their
	 * settings, and with nothing set it is silent */
	mCoreConfigSetDefaultIntValue(config, "volume", 0x100);
	mCoreConfigSetDefaultIntValue(config, "allowOpposingDirections", strcmp(opposite, "blocked") ? 1 : 0);
	char rumble[8] = "off";
	wbx_setting_str("rumble", rumble, sizeof rumble);
	g_rumbleShow = !strcmp(rumble, "on");
	if (!is_gba())
	{
		const char *gbModel = kMachine[g_model].gbModel;
		mCoreConfigSetDefaultValue(config, "gb.model", gbModel);
		mCoreConfigSetDefaultValue(config, "sgb.model", gbModel);
		mCoreConfigSetDefaultValue(config, "cgb.model", gbModel);
		mCoreConfigSetDefaultValue(config, "cgb.hybridModel", gbModel);
		mCoreConfigSetDefaultValue(config, "cgb.sgbModel", gbModel);
		mCoreConfigSetDefaultIntValue(config, "sgb.borders", 1);
	}
	/* the options above, and nothing of a file: mCoreLoadConfig would also
	 * read mGBA's own settings file on the computer (mCoreConfigLoad) */
	mCoreLoadForeignConfig(g_core, &g_core->config);
	/* the BIOS is the core's to give (below): mGBA must never look for one
	 * in its own folder on the computer */
	g_core->opts.useBios = false;

	g_core->setVideoBuffer(g_core, g_draw, kStride);
	g_core->setAudioBufferSize(g_core, kAudioBuffer);

	/* the cartridge's clock: the project's date, then the machine's frames */
	g_core->rtc.override = RTC_CUSTOM_START;
	g_core->rtc.custom = &g_clock;
	g_core->setPeripheral(g_core, mPERIPH_ROTATION, &g_rotation);
	g_core->setPeripheral(g_core, mPERIPH_RUMBLE, &g_rumble);
	if (is_gba())
		g_core->setPeripheral(g_core, mPERIPH_GBA_LUMINANCE, &g_lux);

	if (!g_core->loadROM(g_core, rom))
	{
		snprintf(g_loadError, sizeof g_loadError, "error.not_loaded" TEXT_ARG "%s", g_gameName);
		return 0;
	}

	/* the cartridge's memory at the start: empty, or the project's saved
	 * data; mGBA keeps it in memory, so it is part of every savestate */
	void *saved = NULL;
	long savedSize = 0;
	if (wbx_slot_count("savedata") > 0)
	{
		char name[256];
		if (wbx_slot_name("savedata", 0, name, sizeof name))
			saved = read_file(name, &savedSize);
	}
	/* A Game Boy cartridge with an MBC3 clock keeps, after its memory, the
	 * clock's registers and the time they were written (48 bytes, or 44
	 * with a 32-bit time, the layout mGBA, VBA and BGB share). mGBA moves
	 * the clock on by the time since then; the core says none passed: the
	 * time is made the project's Clock start, so a saved game starts its
	 * clock where it was saved, the same on every computer. */
	if (saved && !is_gba() && size > 0x147)
	{
		const uint8_t type = ((const uint8_t *)g_romData)[0x147];
		if (type == 0x0F || type == 0x10)
		{
			uint8_t *b = saved;
			if (savedSize % 1024 == 48)
				for (int k = 0; k < 8; k++)
					b[savedSize - 8 + k] = (uint8_t)((uint64_t)g_clockStart >> (8 * k));
			else if (savedSize % 1024 == 44)
				for (int k = 0; k < 4; k++)
					b[savedSize - 4 + k] = (uint8_t)((uint64_t)g_clockStart >> (8 * k));
		}
	}
	struct VFile *save = VFileMemChunk(saved, saved ? (size_t)savedSize : 0);
	free(saved);
	g_core->loadSave(g_core, save);

	/* The BIOS or boot ROM: the console's own start-up program. Without it
	 * the Game Boy Advance runs on mGBA's own BIOS, written by mGBA's
	 * authors, and starts the game as the BIOS would leave it; the Game Boy
	 * starts the game in the state its boot ROM would have left. */
	if (useBios)
	{
		long biosSize = 0;
		g_biosData = read_file(kMachine[g_model].file, &biosSize);
		if (!g_biosData || biosSize != kMachine[g_model].size)
		{
			snprintf(g_loadError, sizeof g_loadError, "error.bios" TEXT_ARG "%s" TEXT_ARG "%ld",
				kMachine[g_model].file, kMachine[g_model].size);
			return 0;
		}
		struct VFile *bf = VFileFromMemory(g_biosData, (size_t)biosSize);
		if (!g_core->loadBIOS(g_core, bf, 0))
		{
			snprintf(g_loadError, sizeof g_loadError, "error.bios" TEXT_ARG "%s" TEXT_ARG "%ld",
				kMachine[g_model].file, kMachine[g_model].size);
			return 0;
		}
	}
	g_core->opts.skipBios = !useBios;

	static struct mCoreCallbacks callbacks;
	memset(&callbacks, 0, sizeof callbacks);
	callbacks.keysRead = keys_read;
	g_core->addCoreCallbacks(g_core, &callbacks);

	g_core->reset(g_core);

	g_buttonCount = (is_gba() ? kGbaButtons : kGbButtons) + 1;
	g_axisCount = is_gba() ? kGbaAxes : kGbAxes;
	memset(g_picture, 0, sizeof g_picture);
	g_core->currentVideoSize(g_core, &g_width, &g_height);
	g_frameCount = 0;
	return 1;
}

ECL_EXPORT int GetButtonCount(void) { return g_buttonCount; }
ECL_EXPORT const char *GetButtonName(int32_t i)
{
	if (i < 0 || i >= g_buttonCount)
		return "";
	return i == g_buttonCount - 1 ? "Power" : kButtonNames[i];
}
ECL_EXPORT int IsButtonActive(int32_t i) { return i >= 0 && i < g_buttonCount; }
ECL_EXPORT void SetButton(int32_t i, int32_t state)
{
	if (i >= 0 && i < g_buttonCount)
		g_held[i] = state != 0;
}

/* the sensors this cartridge has */
static bool has_sensor(int axis)
{
	if (is_gba())
	{
		const struct GBA *gba = g_core->board;
		const uint32_t devices = gba->memory.hw.devices;
		return axis == kTiltX || axis == kTiltY ? (devices & HW_TILT) != 0
			: axis == kGyroZ ? (devices & HW_GYRO) != 0
			: (devices & HW_LIGHT_SENSOR) != 0;
	}
	const struct GB *gb = g_core->board;
	return (axis == kTiltX || axis == kTiltY) && gb->memory.mbcType == GB_MBC7;
}
ECL_EXPORT int GetAxisCount(void) { return g_axisCount; }
ECL_EXPORT const char *GetAxisName(int32_t i) { return i >= 0 && i < g_axisCount ? kAxisNames[i] : ""; }
ECL_EXPORT int IsAxisActive(int32_t i) { return i >= 0 && i < g_axisCount && has_sensor(i); }
ECL_EXPORT void SetAxis(int32_t i, int32_t value)
{
	if (i < 0 || i >= g_axisCount)
		return;
	if (i == kLight)
		value = value < 0 ? 0 : value > 255 ? 255 : value;
	else
		value = value < -32768 ? -32768 : value > 32767 ? 32767 : value;
	g_axis[i] = value;
}

ECL_EXPORT void FrameAdvance(uint64_t packed)
{
	(void)packed;
	g_inputReads = 0;
	g_rumbleFrame = g_rumbleOn;

	/* Power: pressed (held now and not on the frame before), the console
	 * starts again from power-on */
	const bool power = g_held[g_buttonCount - 1];
	if (power && !g_powerWasHeld)
		g_core->reset(g_core);
	g_powerWasHeld = power;

	uint32_t keys = 0;
	for (int b = 0; b < g_buttonCount - 1; b++)
		if (g_held[b])
			keys |= 1u << kButtonBits[b];
	g_core->setKeys(g_core, keys);

	g_core->runFrame(g_core);
	show();
	take_sound();

	g_frameCount++;
	g_inputRead = g_inputReads > 0;
}

ECL_EXPORT int InputWasRead(void) { return g_inputRead; }
ECL_EXPORT void SetRenderingEnabled(int on) { g_render = on != 0; }

ECL_EXPORT uint32_t *GetVideoBgra(void) { return g_picture; }
ECL_EXPORT int GetVideoWidth(void) { return (int)g_width; }
ECL_EXPORT int GetVideoHeight(void) { return (int)g_height; }
ECL_EXPORT int GetDisplayAspectX(void) { return (int)g_width; }
ECL_EXPORT int GetDisplayAspectY(void) { return (int)g_height; }
/* the console's clock over a frame's cycles: 16,777,216 over 280,896 for the
 * Game Boy Advance (59.73 a second), 4,194,304 over 70,224 for the Game Boy */
ECL_EXPORT int GetVsyncNumerator(void) { return g_core ? g_core->frequency(g_core) : 16777216; }
ECL_EXPORT int GetVsyncDenominator(void) { return g_core ? g_core->frameCycles(g_core) : 280896; }

ECL_EXPORT int16_t *GetAudio(void) { return g_audio; }
ECL_EXPORT int GetAudioSampleCount(void) { return g_audioFrames; }

/* ---- memory ------------------------------------------------------------------
 * The memory areas mGBA lists for the machine (its listMemoryBlocks), under
 * mGBA's own names: on the Game Boy Advance BIOS, EWRAM, IWRAM, MMIO,
 * Palette, VRAM, OAM and ROM; on the Game Boy ROM Bank (the whole ROM),
 * VRAM, WRAM, OAM, MMIO and HRAM, and SRAM where the cartridge has it. A
 * Game Boy Advance cartridge's saved data is not one of them: mGBA learns its
 * kind only when the game first uses it, and Export Save Data has it. */
enum { kMaxDomains = 16 };
static struct { const char *name; uint8_t *ptr; int64_t size; bool writable; } g_domains[kMaxDomains];
static int g_domainCount = -1;

static void list_domains(void)
{
	if (g_domainCount >= 0 || !g_core)
		return;
	g_domainCount = 0;
	const struct mCoreMemoryBlock *blocks;
	const size_t n = g_core->listMemoryBlocks(g_core, &blocks);
	for (size_t i = 0; i < n && g_domainCount < kMaxDomains; i++)
	{
		if (blocks[i].flags & mCORE_MEMORY_VIRTUAL)
			continue;
		/* the Game Boy Advance's ROM, seen at three places: once */
		if (is_gba() && (blocks[i].id == GBA_REGION_ROM1 || blocks[i].id == GBA_REGION_ROM2 || blocks[i].id == GBA_REGION_SRAM))
			continue;
		/* a Game Boy cartridge's memory: mGBA maps it anew when it writes
		 * the clock's registers after it, so it has no one place (the bus
		 * shows the bank in use at A000, and Export Save Data all of it) */
		if (!is_gba() && blocks[i].id == GB_REGION_EXTERNAL_RAM)
			continue;
		size_t size = 0;
		uint8_t *ptr = g_core->getMemoryBlock(g_core, blocks[i].id, &size);
		if (!ptr || !size)
			continue;
		g_domains[g_domainCount].name = blocks[i].shortName;
		g_domains[g_domainCount].ptr = ptr;
		g_domains[g_domainCount].size = (int64_t)size;
		g_domains[g_domainCount].writable = (blocks[i].flags & mCORE_MEMORY_WRITE) != 0;
		g_domainCount++;
	}
}

ECL_EXPORT int GetMemoryDomainCount(void) { list_domains(); return g_domainCount < 0 ? 0 : g_domainCount; }
ECL_EXPORT const char *GetMemoryDomainName(int i) { list_domains(); return i >= 0 && i < g_domainCount ? g_domains[i].name : ""; }
ECL_EXPORT uint8_t *GetMemoryDomainPtr(int i) { list_domains(); return i >= 0 && i < g_domainCount ? g_domains[i].ptr : NULL; }
ECL_EXPORT int64_t GetMemoryDomainSize(int i) { list_domains(); return i >= 0 && i < g_domainCount ? g_domains[i].size : 0; }
ECL_EXPORT int GetMemoryDomainWritable(int i) { list_domains(); return i >= 0 && i < g_domainCount && g_domains[i].writable; }

/* The system bus: what the processor sees, read as mGBA's debugger reads it
 * (rawRead8), with two places read from the machine's own copy instead,
 * because a read there through the bus would change the machine: the I/O
 * registers (on the Game Boy a read of the keypad counts as the game reading
 * it), and a Game Boy Advance cartridge's saved data (a read lets mGBA decide
 * what kind it is). */
ECL_INVISIBLE static uint8_t g_busBuf[0x10000];
ECL_INVISIBLE static int64_t g_busRanges[2 * 12];

static uint8_t bus_peek(uint32_t a)
{
	if (is_gba())
	{
		struct GBA *gba = g_core->board;
		if ((a >> 24) == GBA_REGION_IO)
		{
			const uint32_t off = a & 0x00FFFFFF;
			if (off >= GBA_SIZE_IO)
				return 0;
			return (uint8_t)(gba->memory.io[off >> 1] >> ((off & 1) * 8));
		}
		if ((a >> 24) == GBA_REGION_SRAM || (a >> 24) == GBA_REGION_SRAM_MIRROR)
		{
			const struct GBASavedata *s = &gba->memory.savedata;
			const uint32_t off = a & 0xFFFF;
			if ((s->type == GBA_SAVEDATA_SRAM && off < GBA_SIZE_SRAM) || (s->type == GBA_SAVEDATA_SRAM512 && off < GBA_SIZE_SRAM512))
				return s->data[off];
			if ((s->type == GBA_SAVEDATA_FLASH512 || s->type == GBA_SAVEDATA_FLASH1M) && s->currentBank)
				return s->currentBank[off];
			return 0xFF;
		}
		return (uint8_t)g_core->rawRead8(g_core, a, -1);
	}
	struct GB *gb = g_core->board;
	if ((a >= GB_BASE_IO && a < GB_BASE_HRAM) || a == 0xFFFF)
		return gb->memory.io[a & 0x7F] ;
	return (uint8_t)g_core->rawRead8(g_core, a, -1);
}

ECL_EXPORT int32_t GetBusCount(void) { return g_core ? 1 : 0; }
ECL_EXPORT const char *GetBusName(int32_t bus) { return bus == 0 ? "System Bus" : ""; }
ECL_EXPORT int64_t GetBusSize(int32_t bus) { return bus == 0 ? (is_gba() ? 0x10000000 : 0x10000) : 0; }
ECL_EXPORT int32_t GetBusWritable(int32_t bus) { return bus == 0; }
ECL_EXPORT int32_t PeekBus(int32_t bus, int32_t addr)
{
	if (bus != 0 || addr < 0 || addr >= GetBusSize(0))
		return 0;
	return bus_peek((uint32_t)addr);
}
ECL_EXPORT const int64_t *GetBusRanges(int32_t bus)
{
	if (bus != 0 || !g_core)
		return NULL;
	int n = 0;
	if (is_gba())
	{
		const struct GBA *gba = g_core->board;
		const int64_t r[][2] = {
			{ GBA_BASE_BIOS, GBA_SIZE_BIOS }, { GBA_BASE_EWRAM, GBA_SIZE_EWRAM }, { GBA_BASE_IWRAM, GBA_SIZE_IWRAM },
			{ GBA_BASE_IO, GBA_SIZE_IO }, { GBA_BASE_PALETTE_RAM, GBA_SIZE_PALETTE_RAM }, { GBA_BASE_VRAM, GBA_SIZE_VRAM },
			{ GBA_BASE_OAM, GBA_SIZE_OAM }, { GBA_BASE_ROM0, (int64_t)gba->memory.romSize },
		};
		for (size_t i = 0; i < sizeof r / sizeof r[0]; i++, n++)
		{
			g_busRanges[n * 2] = r[i][0];
			g_busRanges[n * 2 + 1] = r[i][1];
		}
	}
	else
	{
		g_busRanges[0] = 0;
		g_busRanges[1] = 0x10000;
		n = 1;
	}
	g_busRanges[n * 2] = 0;
	g_busRanges[n * 2 + 1] = 0;
	return g_busRanges;
}
ECL_EXPORT const uint8_t *ReadBus(int32_t bus, int64_t addr, int32_t len)
{
	if (bus != 0 || addr < 0 || len < 0 || len > 0x10000 || addr + len > GetBusSize(0))
		return NULL;
	for (int32_t i = 0; i < len; i++)
		g_busBuf[i] = bus_peek((uint32_t)(addr + i));
	return g_busBuf;
}
ECL_EXPORT void PokeBus(int32_t bus, int32_t addr, int32_t value)
{
	if (bus == 0 && addr >= 0 && addr < GetBusSize(0))
		g_core->rawWrite8(g_core, (uint32_t)addr, -1, (uint8_t)value);
}

/* ---- the processor's registers (CPU Registers, Lua's emu.getregister) ----
 * read from mGBA's processor as it holds them: on the ARM7TDMI the program
 * counter (r15) is two instructions ahead of the one running, as on the
 * console. */
static const char *const kArmRegs[] = {
	"r0", "r1", "r2", "r3", "r4", "r5", "r6", "r7", "r8", "r9", "r10", "r11", "r12",
	"sp", "lr", "pc", "cpsr", "spsr",
};
static const char *const kSm83Regs[] = { "a", "f", "b", "c", "d", "e", "h", "l", "sp", "pc" };
ECL_EXPORT int32_t GetRegisterCount(void)
{
	if (!g_core)
		return 0;
	return is_gba() ? (int32_t)(sizeof kArmRegs / sizeof kArmRegs[0]) : (int32_t)(sizeof kSm83Regs / sizeof kSm83Regs[0]);
}
ECL_EXPORT const char *GetRegisterName(int32_t i)
{
	if (i < 0 || i >= GetRegisterCount())
		return "";
	return is_gba() ? kArmRegs[i] : kSm83Regs[i];
}
ECL_EXPORT int32_t GetRegisterBits(int32_t i)
{
	if (i < 0 || i >= GetRegisterCount())
		return 0;
	return is_gba() ? 32 : i < 8 ? 8 : 16;
}
ECL_EXPORT int64_t GetRegisterValue(int32_t i)
{
	if (i < 0 || i >= GetRegisterCount())
		return 0;
	if (is_gba())
	{
		const struct ARMCore *cpu = g_core->cpu;
		if (i < 16)
			return (uint32_t)cpu->gprs[i];
		return i == 16 ? (uint32_t)cpu->cpsr.packed : (uint32_t)cpu->spsr.packed;
	}
	const struct SM83Core *cpu = g_core->cpu;
	switch (i)
	{
	case 0: return cpu->a;
	case 1: return cpu->f.packed;
	case 2: return cpu->b;
	case 3: return cpu->c;
	case 4: return cpu->d;
	case 5: return cpu->e;
	case 6: return cpu->h;
	case 7: return cpu->l;
	case 8: return cpu->sp;
	default: return cpu->pc;
	}
}
ECL_EXPORT const char *GetRegisterRoles(void)
{
	if (!g_core)
		return "";
	return is_gba() ? "pc pc\nsp sp\nflags cpsr\n" : "pc pc\nsp sp\nflags f\n";
}

/* ---- Export Save Data ---------------------------------------------------------
 * The cartridge's battery-backed memory as mGBA writes a .sav file (for a
 * Game Boy cartridge with a clock, the clock's registers after it), under the
 * game's name with .sav. */
static char g_saveName[256 + 8];
/* the largest: a Game Boy Advance cartridge's 128 KB of flash memory, or a
 * Game Boy cartridge's 128 KB with a clock's registers after it. It is copied
 * here without asking mGBA to make a copy (savedataClone allocates, and moves
 * the saved data's file position), so that looking changes nothing in the
 * machine. */
ECL_INVISIBLE static uint8_t g_saveBuf[0x20000 + 0x1000];
ECL_INVISIBLE static size_t g_saveSize;

static size_t save_take(void)
{
	g_saveSize = 0;
	if (!g_core)
		return 0;
	if (is_gba())
	{
		const struct GBA *gba = g_core->board;
		const size_t n = GBASavedataSize(&gba->memory.savedata);
		if (n && n <= sizeof g_saveBuf && gba->memory.savedata.data)
		{
			memcpy(g_saveBuf, gba->memory.savedata.data, n);
			g_saveSize = n;
		}
		return g_saveSize;
	}
	struct GB *gb = g_core->board;
	size_t n = gb->sramSize;
	if (n > sizeof g_saveBuf - 64)
		return 0;
	if (n && gb->memory.sram)
		memcpy(g_saveBuf, gb->memory.sram, n);
	if (gb->memory.mbcType == GB_MBC3_RTC)
	{
		/* the clock's registers as they are now, both as the running and
		 * the latched ones, and now's time: the layout mGBA writes (48
		 * bytes, little-endian), worked out here as mGBA's own latch does
		 * (src/gb/mbc.c), without writing into the machine */
		uint8_t regs[5];
		memcpy(regs, gb->memory.rtcRegs, sizeof regs);
		const time_t now = gb->memory.rtc ? gb->memory.rtc->unixTime(gb->memory.rtc) : clock_now(NULL);
		int64_t t = (int64_t)now - (int64_t)gb->memory.rtcLastLatch;
		int64_t d = regs[0] + t % 60;
		if (d < 0) { d += 60; t -= 60; }
		regs[0] = (uint8_t)(d % 60); t /= 60; t += d / 60;
		d = regs[1] + t % 60;
		if (d < 0) { d += 60; t -= 60; }
		regs[1] = (uint8_t)(d % 60); t /= 60; t += d / 60;
		d = regs[2] + t % 24;
		if (d < 0) { d += 24; t -= 24; }
		regs[2] = (uint8_t)(d % 24); t /= 24; t += d / 24;
		d = regs[3] + ((regs[4] & 1) << 8) + (t & 0x1FF);
		regs[3] = (uint8_t)d;
		regs[4] = (uint8_t)((regs[4] & 0xFE) | ((d >> 8) & 1));
		if (d & 0x200)
			regs[4] |= 0x80;
		uint8_t *out = g_saveBuf + n;
		memset(out, 0, 48);
		for (int k = 0; k < 5; k++)
		{
			out[k * 4] = regs[k];
			out[20 + k * 4] = regs[k];
		}
		for (int k = 0; k < 8; k++)
			out[40 + k] = (uint8_t)((uint64_t)now >> (8 * k));
		n += 48;
	}
	else if (gb->sramVf)
	{
		/* another kind of clock (HuC3, TAMA5): what mGBA last wrote after
		 * the memory in the file */
		const ssize_t whole = gb->sramVf->size(gb->sramVf);
		if (whole > (ssize_t)n && (size_t)whole <= sizeof g_saveBuf)
		{
			const uint8_t *file = gb->sramVf->map(gb->sramVf, (size_t)whole, MAP_READ);
			if (file)
			{
				memcpy(g_saveBuf + n, file + n, (size_t)whole - n);
				n = (size_t)whole;
			}
		}
	}
	g_saveSize = n;
	return g_saveSize;
}
ECL_EXPORT int32_t GetSaveDataFileCount(void) { return save_take() > 0; }
ECL_EXPORT const char *GetSaveDataFileName(int32_t i)
{
	if (i != 0)
		return "";
	char base[256];
	snprintf(base, sizeof base, "%s", g_gameName);
	char *dot = strrchr(base, '.');
	if (dot)
		*dot = '\0';
	snprintf(g_saveName, sizeof g_saveName, "%s.sav", base);
	return g_saveName;
}
ECL_EXPORT int64_t GetSaveDataFileSize(int32_t i) { return i == 0 ? (int64_t)save_take() : 0; }
ECL_EXPORT const uint8_t *GetSaveDataFileBuffer(int32_t i)
{
	if (i != 0 || !save_take())
		return NULL;
	return g_saveBuf;
}

#ifndef CHIMERA_GUEST
/* For the native test runner only (run-native.c, MGBA_SHOW_IDLE): what mGBA
 * made of the Idle-loop skipping setting, and the loop it found. */
void mgba_idle_state(int *optimization, uint32_t *loop)
{
	*optimization = -9;
	*loop = 0;
	if (g_core && is_gba())
	{
		const struct GBA *gba = g_core->board;
		*optimization = gba->idleOptimization;
		*loop = gba->idleLoop;
	}
}
#endif
