# REAPER Offline Transcript Track

Create a transcript track inside a REAPER project from one or more selected WAV media items, using only local/offline tools.

The repo also includes a second offline automation for syncing phone/camera video files to the selected reference audio track (one or more WAV items joined end-to-end).
It also includes actions for splitting track items on a repeating interval pattern (default 4,2 seconds), nudged to low-energy points in the waveform.

The workflow is intentionally simple and reliable:

- Select one or more WAV media items in REAPER.
- Run the blocking ReaScript action, or use the background launcher plus importer.
- The worker runs `whisper.cpp` offline.
- REAPER creates a fresh `Transcript` track below the source track.
- Each transcript segment becomes an empty item with text notes.

Example timeline:

```text
Main Event Audio: |---------------- recording ----------------|

Transcript:       | 🦊 Welcome everyone. | 🐼 Thanks for joining. | 🦊 Let's begin. |
```

## Current scope

Implemented:

- **Multi-item support** — select any number of WAV items; each is transcribed in sequence.
- Selection-based WAV input with trimmed-item support.
- Fresh transcript track creation.
- Timeline-aligned empty items.
- Emoji speaker prefixes.
- Stable speaker-to-emoji mapping.
- Offline `whisper.cpp` integration (English and multilingual models).
- **Progress window** — a titled console window opens per item showing chunk-by-chunk progress, elapsed time, and ETA while REAPER's UI is frozen.
- **Error recovery** — if a chunk fails, an error-marker item is inserted in the transcript at the correct time and processing continues with the next chunk.
- **Resume support** — re-running the action skips any chunks that were already successfully transcribed in a previous run.
- **Background workflow** — `outlaw_create_transcript_track_background.lua` launches transcription jobs without freezing REAPER, and `outlaw_import_transcript_track.lua` builds the transcript track later from the completed results.
- TSV output for robust ReaScript parsing.
- JSON output for metadata and future tooling.
- **Audio-aware track splits** — split a selected track using its own waveform or a separate reference track; optionally apply the same split times to all project tracks.

Planned:

- Offline speaker diarization.
- Speaker-based item colors.
- Optional SRT/VTT export.

## Repository layout

```text
reaper-offline-transcript/
├── config.example.json
├── reaper/
│   ├── config_setup.lua
│   ├── outlaw_create_transcript_track.lua
│   ├── outlaw_create_transcript_track_background.lua
│   ├── outlaw_import_transcript_track.lua
│   ├── outlaw_sync_videos_to_audio.lua
│   ├── outlaw_split_track_at_low_points.lua
│   ├── outlaw_split_track_using_reference_audio.lua
│   └── split_track_helpers.lua
├── worker/
│   ├── offline_transcribe.py
│   ├── background_launcher.py
│   └── sync_videos.py
├── tests/
│   └── test_offline_transcribe.py
└── docs/
    ├── ARCHITECTURE.md
    ├── INSTALL.md
    └── VIDEO_SYNC.md
```

## Requirements

- REAPER with ReaScript enabled.
- Python 3.10 or newer.
- Local FFmpeg and FFprobe binaries.
- A local `whisper.cpp` command-line binary.
- A local Whisper model file — use a multilingual model (e.g. `ggml-small.bin`) for non-English or mixed-language audio; use `ggml-base.en.bin` for English-only.

No internet connection is required at runtime once tools and models are installed.

## Quick start

### Install with ReaPack

1. In REAPER, open **Extensions > ReaPack > Import repositories**.
2. Add `https://github.com/karan-agarwal/reaper-utils/raw/main/index.xml`.
3. Open **Extensions > ReaPack > Browse packages** and install the **outlaw_create_transcript_track.lua** package. It includes all six actions and their local Python workers.
4. Run a transcription or video-sync `outlaw` action. If `config.json` is missing, it offers to copy an existing config or create one by asking for Python, FFmpeg, `whisper.cpp`, and the local model. Split actions do not need this config.
5. In REAPER's Action List, search for "outlaw" and run the installed action.

### Install manually

1. Copy `config.example.json` to `config.json` in the repository root.
2. Edit `config.json` with paths to your local FFmpeg, `whisper.cpp` binary, and model. The workers are found relative to the Lua action files.
3. In REAPER, install the `outlaw_*.lua` actions under `reaper/` as ReaScript actions.
4. Select one or more WAV media items and run the action.
5. If you use the blocking script, a progress window opens for each item and REAPER's UI will be unresponsive until all items finish.
6. If you use the background launcher, REAPER stays responsive and you later run the importer to build the transcript track from the finished TSV files.

See [docs/INSTALL.md](docs/INSTALL.md) for detailed setup.

For video alignment, see [docs/VIDEO_SYNC.md](docs/VIDEO_SYNC.md).

For audio-aware splitting, select one target track and run either **outlaw: Split selected track at low-energy points** or **outlaw: Split selected track using reference track audio**. One form collects the comma-separated repeating interval pattern (default `4,2` seconds) and whether to apply splits to all tracks (`yes`/`no`); the reference-track action also includes the source track number. Each action reports how many splits it added. Details are in [docs/INSTALL.md](docs/INSTALL.md).

## How transcript items are created

The ReaScript creates normal REAPER empty items. It stores transcript text in the item notes and item name, so the transcript remains editable inside the project.

Text is intentionally split into short items rather than one huge paragraph. This keeps the timeline readable and makes manual corrections easier.

Items containing the whole word `next` receive an extra highlight emoji:

```text
🦊 ➡️ Next we will discuss budget.
```

This is configurable with `highlight_word` and `highlight_emoji` in `config.json`.

## Speaker labels

The MVP uses a single default speaker unless diarization data is added later. Speaker IDs are rendered with compact emoji labels:

```text
speaker_1 -> 🦊
speaker_2 -> 🐼
speaker_3 -> 🐸
```

Emoji assignment is deterministic, so rerunning the same transcript does not randomly change labels.

## Offline runtime guarantee

The runtime path uses only local files and local executables:

- REAPER runs the Lua action locally.
- Python uses only the standard library.
- FFmpeg converts bounded chunks of the selected WAV item region to 16 kHz mono WAV locally.
- `whisper.cpp` runs against a local model file one chunk at a time.
- Transcript JSON/TSV files are written to the local REAPER resource directory.

The scripts do not make network requests.

Large uncompressed WAV files are processed in configurable chunks (`max_audio_chunk_seconds`, default `600`) to avoid one massive temporary WAV or one huge Whisper invocation.

If a chunk fails (e.g. a whisper.cpp encoding error), an error-marker item is inserted in the transcript at the correct position and the remaining chunks continue. On re-run, any chunk whose `whisper_NNNN.json` file is still on disk is skipped and reused automatically.

## License

No license has been chosen yet. Add a license before publishing if you want others to use or contribute to the project.
