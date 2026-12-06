# TAWIR (v3.1.1)

A Conversational Agent for Pangasinan Language Preservation.

## Overview

TAWIR is a cross-platform Flutter application built to preserve, promote, and facilitate fluent communication in the Pangasinan language (Salitan Pangasinan). It connects to a backend on Modal that serves the fine-tuned Pangasinan Llama 3.1 8B model (the Epoch 3 model, as an 8-bit GGUF file).

## Features

- Pangasinan conversation: the backend wraps each conversation in the same system line and Llama 3.1 chat template that were used in training.
- Streamed replies: answers appear word by word from the backend's `/v1/agent` endpoint, with `/v1/chat/completions` as a fallback.
- Sampling settings: temperature, top-p, min-p, repeat penalty, maximum tokens, and seed can be changed in the app. Until they are changed, the backend's own settings apply (temperature 0.10, top-p 0.85, up to 1,024 tokens, seed 42).
- Cross-Platform Support: Compatible with Android, Windows, Web, macOS, Linux, and iOS.

## Backend

The app talks to the backend script [`backend/tawir_modal.py`](backend/tawir_modal.py), deployed on Modal as the app `tawir`. It serves `tawir-final-pag-llama-3.1-epoch3-Q8_0.gguf` with llama-cpp-python on one NVIDIA T4 GPU and offers three endpoints:

- `GET /health`: the backend's status and model file
- `POST /v1/agent`: the reply, streamed as Server-Sent Events (`token`, `done`, `error`)
- `POST /v1/chat/completions`: the whole reply at once

To deploy it with the [Modal CLI](https://modal.com/docs/reference/cli/run):

```bash
# 1. Upload the model file once (from backend/model/, or give --path; --force replaces it)
modal run backend/tawir_modal.py::upload
# 2. Deploy; Modal prints the app's URL (https://<workspace>--tawir.modal.run)
modal deploy backend/tawir_modal.py
```

The model file is not stored in this repository.

Give the backend's address when you run or build the app:

```bash
flutter run --dart-define=TAWIR_SERVER_URL=https://<workspace>--tawir.modal.run
```

Optionally, `--dart-define=TAWIR_PASSCODE=<passcode>` limits each user to 5 requests until they enter the passcode. Without it, requests are not limited.

## Getting Started

### Prerequisites

- Flutter SDK (Dart 3.11.0 or higher)
- Android SDK / Windows Build Tools (depending on target platform)

### Installation

1. Clone this repository:
```bash
git clone https://github.com/iamk1ruu/tawir.git
cd tawir
```

2. Install dependencies:
```bash
flutter pub get
```

3. Run the application:
```bash
flutter run --dart-define=TAWIR_SERVER_URL=https://<workspace>--tawir.modal.run
```

### Building Releases

Add the same `--dart-define=TAWIR_SERVER_URL=...` option to each build command.

- Android APK:
```bash
flutter build apk --release --dart-define=TAWIR_SERVER_URL=https://<workspace>--tawir.modal.run
```

- Windows Executable:
```bash
flutter build windows --release --dart-define=TAWIR_SERVER_URL=https://<workspace>--tawir.modal.run
```

- Web Production Bundle:
```bash
flutter build web --release --dart-define=TAWIR_SERVER_URL=https://<workspace>--tawir.modal.run
node server.js
```
`server.js` serves `build/web` at http://localhost:8080.
