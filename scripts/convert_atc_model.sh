#!/usr/bin/env bash
# Converts an ATC-tuned Whisper model from Hugging Face into the WhisperKit (Core ML) format
# the iPhone app runs. Run on your Mac (Apple silicon). Takes roughly 20–60 minutes the first time.
#
#   ./scripts/convert_atc_model.sh                                   # default ATC model
#   ./scripts/convert_atc_model.sh jlvdoorn/whisper-large-v3-atco2-asr-atcosim
#
# When it finishes, copy the printed folder into the app:
#   Finder > your iPhone > Files > ATC Live > Models
# then pick it in the app under Settings > Speech model.

set -euo pipefail

MODEL="${1:-SingularityUS/ATC-whisper-turbo-v1}"
OUT_DIR="${2:-$HOME/ATCModels}"
VENV="${VENV:-$HOME/.venvs/whisperkittools}"

if ! command -v python3.11 >/dev/null 2>&1; then
  echo "Python 3.11 is required. Install it with:  brew install python@3.11"
  exit 1
fi

if [ ! -d "$VENV" ]; then
  echo "Setting up whisperkittools in $VENV (one time)…"
  python3.11 -m venv "$VENV"
  "$VENV/bin/pip" install --upgrade pip
  "$VENV/bin/pip" install "git+https://github.com/argmaxinc/whisperkittools.git"
fi

mkdir -p "$OUT_DIR"
echo "Converting $MODEL …"
"$VENV/bin/whisperkit-generate-model" --model-version "$MODEL" --output-dir "$OUT_DIR"

MODEL_FOLDER="$OUT_DIR/${MODEL//\//_}"
if [ ! -d "$MODEL_FOLDER/AudioEncoder.mlmodelc" ]; then
  echo "Conversion finished but $MODEL_FOLDER/AudioEncoder.mlmodelc is missing. Check the log above."
  exit 1
fi

# Put the tokenizer and configs next to the model so the app can load it with no internet.
"$VENV/bin/python" - "$MODEL" "$MODEL_FOLDER" <<'PY'
import shutil, sys
from huggingface_hub import hf_hub_download
repo, dest = sys.argv[1], sys.argv[2]
for name in ["tokenizer.json", "tokenizer_config.json", "config.json", "generation_config.json"]:
    try:
        shutil.copy(hf_hub_download(repo_id=repo, filename=name), f"{dest}/{name}")
        print(f"  copied {name}")
    except Exception as e:
        print(f"  skipped {name}: {e}")
PY

# Remove intermediate files the phone doesn't need.
rm -rf "$MODEL_FOLDER/compression_artifacts" 2>/dev/null || true

echo
echo "Done. Model folder:"
echo "  $MODEL_FOLDER"
du -sh "$MODEL_FOLDER"
echo
echo "Next: connect the iPhone, open Finder > iPhone > Files > ATC Live, and drag this folder into Models."
