# ATC Live

An iPhone app that transcribes ATC radio calls **live, on the phone, with no internet connection**, so you can confirm what you heard and read it back accurately. It records every flight, and each transmission is saved as a clip for review and later for training an ATC model tuned to KCCR.

The phone rides on your thigh. The screen shows the last call for your callsign in large type, with numbers in amber, and earlier calls below.

> ATC Live is a listening aid. The screen confirms what you heard; it never replaces it. If your ear and the screen disagree, ask ATC to say again.

## What v0.1 does

- Records the Nflightcam cable input (falls back to the phone mic and warns you).
- Cuts the audio into transmissions as they happen and transcribes each one on the phone with Whisper (WhisperKit), usually a second or two after the transmission ends.
- Shows the **last call** in large type: spoken numbers turned into digits ("one niner right" → "19 right"), numbers in amber, and a **?** after any number the model wasn't sure of. Calls that mention your callsign are marked **FOR US**.
- **Tap to reveal** (optional): the last call stays blurred until you tap, so you read back from your ear first.
- Status strip: recording time, cable or phone mic, input level with the detection threshold, model status, battery, and a heat warning.
- Saves each flight: full audio, a transcript, and one WAV clip per transmission. Play any call back in the Flights tab.

Not in v0.1 yet: the after-landing clean pass, intercom filtering, readback scoring, and Google Drive/Sheets sync. Those come next.

## Set up on your Mac (once)

1. Install XcodeGen, which generates the Xcode project from `project.yml`:
   ```sh
   brew install xcodegen
   ```
2. Get the code and generate the project:
   ```sh
   git clone https://github.com/emonterrubio/atc-live.git
   cd atc-live
   xcodegen
   open ATCLive.xcodeproj
   ```
3. In Xcode, select the **ATCLive** target → **Signing & Capabilities** → choose your **Team**. If the bundle ID `com.edmonterrubio.atclive` is taken, change it.
   Tip: put your Team ID in `project.yml` (`DEVELOPMENT_TEAM`) so it survives the next `xcodegen`.
4. Plug in your iPhone. If asked, turn on **Developer Mode** on the phone (Settings → Privacy & Security → Developer Mode) and restart it.
5. Pick your iPhone as the run destination and press **Run** (⌘R). The Run scheme builds in Release mode, because the speech model is much faster that way.
6. On first launch, allow microphone access.

If the first build fails, copy the error into a message and I'll fix it.

## Prepare the speech model (on Wi-Fi, before you fly)

Settings → **Speech model** → **Prepare model**.

- It downloads about 630 MB (Whisper large-v3 turbo).
- The first load then optimizes the model for the phone's Neural Engine, which can take several minutes. Keep the app open.
- When the brain icon in the status strip turns green, you're set. From then on it works in airplane mode.

If the phone runs hot in flight, switch to **Whisper small (English)**: faster and cooler, less accurate.

## Ground test with the cable

Do this on the ramp before trusting it in the air.

1. Turn Bluetooth off so the A30 doesn't take over the audio.
2. Plug the Nflightcam cable into the phone. Master and avionics on; tune ATIS.
3. Live tab → **Start flight**. Check:
   - the **Cable** badge is green (orange "Phone mic" means the cable isn't in use);
   - the level bar moves, turns cyan, and crosses the amber tick when ATIS talks;
   - text appears in the last-call card.
4. If static triggers false calls, raise **Settings → Sensitivity**. If quiet calls are missed, lower it.
5. **Stop flight**, then open the Flights tab and play a few calls back.

## Getting flights onto your Mac

Connect the phone, open **Finder → your iPhone → Files → ATC Live → Flights**. Each flight folder has:

| File | What it is |
| --- | --- |
| `flight.json` | Transcript with timings and confidence |
| `transcript.txt` | Plain-text transcript |
| `audio.caf` | The whole recording (16 kHz mono) |
| `clips/0001.wav` … | One clip per transmission (training data for Phase 3) |

## Try an ATC-tuned model (Phase 1)

Prepare the stock model on the phone first (the ATC model reuses its tokenizer), then on your Mac:

```sh
brew install python@3.11
./scripts/convert_atc_model.sh                                        # SingularityUS/ATC-whisper-turbo-v1
./scripts/convert_atc_model.sh jlvdoorn/whisper-large-v3-atco2-asr-atcosim
```

Copy the printed folder into **Finder → iPhone → Files → ATC Live → Models**, then pick it in **Settings → Speech model** and tap **Load model**. Check each model's license on Hugging Face before relying on it.

## Tests

In Xcode, ⌘U runs the unit tests for number formatting, callsign matching and transmission detection.

## Project layout

```
project.yml                 XcodeGen project definition
ATCLive/
  App/                      App entry and tabs
  Audio/                    Cable capture, transmission detector
  Transcription/            WhisperKit engine, model download and catalog
  ATC/                      Spoken numbers → digits, callsign matching
  Flight/                   Flight session and on-phone storage
  UI/                       Live screen, flights, settings
  Settings/                 User settings
ATCLiveTests/               Unit tests
scripts/convert_atc_model.sh  Convert a Hugging Face ATC model for the phone
```
