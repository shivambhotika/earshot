#!/usr/bin/env python3
"""
Nothing Pilot — Local Kokoro-82M Neural TTS Runner (100% Free, Offline, Apache 2.0)
Uses the downloaded `kokoro-v1.0.int8.onnx` + `voices-v1.0.bin` in ~/Library/Application Support/NothingPilot/models/kokoro-82m.
"""
import os
import subprocess
import sys
import tempfile

MODEL_DIR = os.path.expanduser("~/Library/Application Support/NothingPilot/models/kokoro-82m")
MODEL_PATH = os.path.join(MODEL_DIR, "kokoro-v1.0.int8.onnx")
VOICES_PATH = os.path.join(MODEL_DIR, "voices-v1.0.bin")


def main():
    text = " ".join(sys.argv[1:]).strip()
    if not text:
        return
    voice = os.environ.get("NOTHING_PILOT_KOKORO_VOICE", "af_heart")
    speed = float(os.environ.get("NOTHING_PILOT_KOKORO_SPEED", "1.05"))

    if not (os.path.exists(MODEL_PATH) and os.path.exists(VOICES_PATH)):
        sys.exit(2)

    from kokoro_onnx import Kokoro
    import soundfile as sf

    kokoro = Kokoro(MODEL_PATH, VOICES_PATH)
    samples, sample_rate = kokoro.create(text, voice=voice, speed=speed, lang="en-us")

    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        wav_path = tmp.name

    try:
        sf.write(wav_path, samples, sample_rate)
        subprocess.run(["afplay", wav_path], check=False)
    finally:
        if os.path.exists(wav_path):
            os.remove(wav_path)


if __name__ == "__main__":
    main()
