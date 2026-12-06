import json
import os
import queue
import threading

import modal

APP_NAME = os.environ.get("TAWIR_APP", "tawir")
VOLUME_NAME = os.environ.get("TAWIR_VOLUME", "tawir-models")
GPU = os.environ.get("TAWIR_GPU", "T4")
GGUF = "tawir-final-pag-llama-3.1-epoch3-Q8_0.gguf"
LOCAL_GGUF = os.path.join(os.path.dirname(os.path.abspath(__file__)), "model", GGUF)
MODELS_DIR = "/models"
N_CTX = 8192
STOPS = ["<|eot_id|>", "<|start_header_id|>"]
SYSTEM = ("You are a friendly and respectful companion from Pangasinan. Answer in Pangasinan, unless the user "
          "asks for text in another language, such as a translation.")

SAMPLING = {"temperature": 0.10, "top_p": 0.85, "min_p": 0.05, "repeat_penalty": 1.03, "frequency_penalty": 0.3,
            "presence_penalty": 0.0, "max_tokens": 1024, "seed": 42, "top_k": 40}
INT_KEYS = ("max_tokens", "seed", "top_k")


def sampling_for(req: dict) -> dict:
    kw = dict(SAMPLING)
    for k in kw:
        v = req.get(k)
        if isinstance(v, (int, float)) and not isinstance(v, bool):
            kw[k] = int(v) if k in INT_KEYS else float(v)
    if "seed" in req and req["seed"] is None:
        kw.pop("seed")
    kw["max_tokens"] = max(1, min(kw["max_tokens"], 2048))
    return kw


def chat_messages(req: dict) -> list[dict]:
    msgs = [{"role": m["role"], "content": m["content"].strip()} for m in (req.get("messages") or [])
            if isinstance(m, dict) and m.get("role") in ("user", "assistant")
            and isinstance(m.get("content"), str) and m["content"].strip()]
    if not msgs or msgs[-1]["role"] != "user":
        raise ValueError("messages must end with a user message")
    return msgs


def render(msgs: list[dict]) -> str:
    turns = [{"role": "system", "content": SYSTEM}, *msgs]
    return ("".join(f"<|start_header_id|>{m['role']}<|end_header_id|>\n\n{m['content']}<|eot_id|>" for m in turns)
            + "<|start_header_id|>assistant<|end_header_id|>\n\n")


def build_api(llm, lock: threading.Lock):
    from fastapi import FastAPI
    from fastapi.middleware.cors import CORSMiddleware
    from fastapi.responses import JSONResponse, StreamingResponse

    api = FastAPI(title=APP_NAME)
    api.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

    def fit(msgs: list[dict], max_tokens: int) -> str:
        while True:
            prompt = render(msgs)
            if len(msgs) == 1 or len(llm.tokenize(prompt.encode(), add_bos=True, special=True)) + max_tokens <= N_CTX:
                return prompt
            msgs = msgs[1:]
            while msgs[0]["role"] != "user":
                msgs = msgs[1:]

    def generate(req: dict):
        msgs, kw = chat_messages(req), sampling_for(req)
        q: queue.Queue = queue.Queue()

        def work():
            try:
                with lock:
                    for chunk in llm.create_completion(fit(msgs, kw["max_tokens"]), stream=True, stop=STOPS, **kw):
                        q.put(chunk["choices"][0]["text"])
            except Exception as e:
                q.put(e)
            q.put(None)

        threading.Thread(target=work, daemon=True).start()

        def pieces():
            while (item := q.get()) is not None:
                if isinstance(item, Exception):
                    raise item
                yield item

        return pieces()

    def sse(event: str, data: dict) -> str:
        return f"event: {event}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n"

    @api.get("/health")
    def health():
        return {"status": "ok", "model": GGUF}

    @api.post("/v1/agent")
    def agent(req: dict):
        try:
            pieces = generate(req)
        except ValueError as e:
            return JSONResponse({"error": str(e)}, status_code=400)

        def events():
            text = ""
            try:
                for piece in pieces:
                    text += piece
                    yield sse("token", {"text": piece})
                yield sse("done", {"text": text.strip()})
            except Exception as e:
                yield sse("error", {"message": str(e)})

        return StreamingResponse(events(), media_type="text/event-stream")

    @api.post("/v1/chat/completions")
    def chat(req: dict):
        try:
            text = "".join(generate(req)).strip()
        except ValueError as e:
            return JSONResponse({"error": str(e)}, status_code=400)
        return {"object": "chat.completion", "model": GGUF,
                "choices": [{"index": 0, "message": {"role": "assistant", "content": text}, "finish_reason": "stop"}]}

    return api


image = (
    modal.Image.from_registry("nvidia/cuda:12.4.1-runtime-ubuntu22.04", add_python="3.11")
    .env({"LD_LIBRARY_PATH": "/usr/local/cuda/lib64:/usr/local/cuda/targets/x86_64-linux/lib"})
    .run_commands("echo /usr/local/cuda/lib64 > /etc/ld.so.conf.d/cuda.conf && "
                  "echo /usr/local/cuda/targets/x86_64-linux/lib >> /etc/ld.so.conf.d/cuda.conf && ldconfig")
    .pip_install("llama-cpp-python==0.3.36", extra_index_url="https://abetlen.github.io/llama-cpp-python/whl/cu124")
    .pip_install("fastapi[standard]==0.143.1")
)
vol = modal.Volume.from_name(VOLUME_NAME, create_if_missing=True)
app = modal.App(APP_NAME)


@app.cls(image=image, gpu=GPU, volumes={MODELS_DIR: vol}, scaledown_window=300, max_containers=1, timeout=600)
@modal.concurrent(max_inputs=4)
class Tawir:
    @modal.enter()
    def load(self):
        from llama_cpp import Llama

        self.llm = Llama(model_path=f"{MODELS_DIR}/{GGUF}", n_gpu_layers=-1, n_ctx=N_CTX, verbose=False)
        self.lock = threading.Lock()

    @modal.asgi_app(label=APP_NAME)
    def web(self):
        return build_api(self.llm, self.lock)


@app.local_entrypoint()
def upload(path: str = LOCAL_GGUF, force: bool = False):
    if not os.path.isfile(path):
        raise SystemExit(f"{path} not found")
    if not force and any(e.path.strip("/") == GGUF for e in vol.listdir("/")):
        print(f"{GGUF} is already on volume {VOLUME_NAME} (--force to replace it)")
        return
    with vol.batch_upload(force=force) as batch:
        batch.put_file(path, f"/{GGUF}")
    print(f"uploaded {path} to volume {VOLUME_NAME}")
