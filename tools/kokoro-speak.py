#!/usr/bin/env python3
"""
Nothing Pilot — Local Kokoro-82M Neural TTS Runner (100% Free, Offline, Apache 2.0)
Supports both single-shot mode (`kokoro-speak.py "text"`) and persistent worker mode
(`kokoro-speak.py --serve`, reading JSON lines from stdin with 5-minute idle exit).
"""
import json
import os
import select
import subprocess
import sys
import tempfile

MODEL_DIR = os.path.expanduser("~/Library/Application Support/NothingPilot/models/kokoro-82m")
MODEL_INT8 = os.path.join(MODEL_DIR, "kokoro-v1.0.int8.onnx")
MODEL_FULL = os.path.join(MODEL_DIR, "kokoro-v1.0.onnx")
VOICES_PATH = os.path.join(MODEL_DIR, "voices-v1.0.bin")


def resolve_model():
    if os.path.exists(MODEL_INT8):
        return MODEL_INT8
    if os.path.exists(MODEL_FULL):
        return MODEL_FULL
    return None


def speak_one(kokoro, sf, text, voice, speed):
    samples, sample_rate = kokoro.create(text, voice=voice, speed=speed, lang="en-us")
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        wav_path = tmp.name
    try:
        sf.write(wav_path, samples, sample_rate)
        subprocess.run(["afplay", wav_path], check=False)
    finally:
        if os.path.exists(wav_path):
            os.remove(wav_path)


def main():
    model_path = resolve_model()
    if not (model_path and os.path.exists(VOICES_PATH)):
        sys.stderr.write(f"Model or voices missing in {MODEL_DIR}\n")
        sys.exit(2)

    from kokoro_onnx import Kokoro
    import soundfile as sf

    default_voice = os.environ.get("NOTHING_PILOT_KOKORO_VOICE", "af_heart")
    default_speed = float(os.environ.get("NOTHING_PILOT_KOKORO_SPEED", "1.05"))
    kokoro = Kokoro(model_path, VOICES_PATH)

    if len(sys.argv) > 1 and sys.argv[1] == "--serve":
        sys.stdout.write("READY\n")
        sys.stdout.flush()
        while True:
            ready, _, _ = select.select([sys.stdin], [], [], 300.0)
            if not ready:
                break  # 5-minute idle exit
            line = sys.stdin.readline()
            if not line:
                break
            try:
                req = json.loads(line)
                text = str(req.get("text", "")).strip()
                if not text:
                    continue
                voice = str(req.get("voice", default_voice))
                speed = float(req.get("speed", default_speed))
                speak_one(kokoro, sf, text, voice, speed)
            except Exception as exc:
                sys.stderr.write(f"worker error: {exc}\n")
                sys.stderr.flush()
        return

    text = " ".join(sys.argv[1:]).strip()
    if not text:
        return
    speak_one(kokoro, sf, text, default_voice, default_speed)


if __name__ == "__main__":
    main()
