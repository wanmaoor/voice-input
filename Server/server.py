"""
Qwen3-ASR local server — OpenAI-compatible /v1/audio/transcriptions endpoint.
Designed for Apple Silicon (MPS backend).

Usage:
    python server.py                          # default: 0.0.0.0:8000
    python server.py --port 8080 --host 127.0.0.1
    python server.py --dtype float16          # use float16 instead of bfloat16
"""

import argparse
import tempfile
import os
from pathlib import Path

import torch
import uvicorn
from fastapi import FastAPI, File, Form, UploadFile
from fastapi.responses import JSONResponse

app = FastAPI(title="Qwen3-ASR Local Server")

# Global model reference — loaded once at startup
_model = None


def get_device_and_dtype(dtype_str: str):
    """Select best device and dtype for current hardware."""
    if torch.backends.mps.is_available():
        device = "mps"
    elif torch.cuda.is_available():
        device = "cuda:0"
    else:
        device = "cpu"

    dtype_map = {
        "bfloat16": torch.bfloat16,
        "float16": torch.float16,
        "float32": torch.float32,
    }
    dtype = dtype_map.get(dtype_str, torch.bfloat16)

    # MPS doesn't support bfloat16 well on older macOS — fallback to float16
    if device == "mps" and dtype == torch.bfloat16:
        dtype = torch.float16

    return device, dtype


def load_model(model_name: str, device: str, dtype):
    """Load Qwen3-ASR model."""
    from qwen_asr import Qwen3ASRModel

    print(f"Loading {model_name} on {device} with {dtype}...")
    model = Qwen3ASRModel.from_pretrained(
        model_name,
        dtype=dtype,
        device_map=device,
        max_inference_batch_size=1,
        max_new_tokens=512,
    )
    print("Model loaded successfully.")
    return model


@app.get("/health")
async def health():
    return {"status": "ok", "model_loaded": _model is not None}


@app.post("/v1/audio/transcriptions")
async def transcribe(
    file: UploadFile = File(...),
    model: str = Form(default="Qwen/Qwen3-ASR-1.7B"),
    language: str = Form(default=None),
):
    """OpenAI-compatible audio transcription endpoint."""
    if _model is None:
        return JSONResponse(
            status_code=503,
            content={"error": "Model not loaded yet"},
        )

    # Save uploaded file to temp location
    suffix = Path(file.filename).suffix if file.filename else ".wav"
    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
        content = await file.read()
        tmp.write(content)
        tmp_path = tmp.name

    try:
        # Map language names to what Qwen3-ASR expects
        lang_map = {
            "zh-CN": "Chinese",
            "zh-TW": "Chinese",
            "en-US": "English",
            "ja-JP": "Japanese",
            "ko-KR": "Korean",
            "chinese": "Chinese",
            "english": "English",
            "japanese": "Japanese",
            "korean": "Korean",
        }
        qwen_lang = lang_map.get(language, language) if language else None

        results = _model.transcribe(
            audio=tmp_path,
            language=qwen_lang,
        )

        text = results[0].text if results else ""
        detected_lang = results[0].language if results else ""

        return {
            "text": text,
            "language": detected_lang,
        }

    except Exception as e:
        return JSONResponse(
            status_code=500,
            content={"error": str(e)},
        )
    finally:
        os.unlink(tmp_path)


def main():
    global _model

    parser = argparse.ArgumentParser(description="Qwen3-ASR Local Server")
    parser.add_argument("--model", default="Qwen/Qwen3-ASR-1.7B", help="Model name or path")
    parser.add_argument("--host", default="127.0.0.1", help="Bind host")
    parser.add_argument("--port", type=int, default=8000, help="Bind port")
    parser.add_argument("--dtype", default="bfloat16", choices=["bfloat16", "float16", "float32"])
    args = parser.parse_args()

    device, dtype = get_device_and_dtype(args.dtype)
    _model = load_model(args.model, device, dtype)

    uvicorn.run(app, host=args.host, port=args.port)


if __name__ == "__main__":
    main()
