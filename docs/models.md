# Choosing a speech model

alo needs a model that is accurate on everyday and technical English, runs on the Mac, and returns text fast enough that dictation feels instant. That rules out anything that needs a server or a large GPU.

## What was compared

All measurements are on an M4 Max with 36 GB of memory, running macOS 27. The model was already loaded, and each time is the median of six runs. The clips are three synthetic sentences and three real recordings of someone dictating to a coding agent.

| Clip | Parakeet v2 | Parakeet Ultra | Apple SpeechAnalyzer |
| --- | --- | --- | --- |
| 5 s | 45 ms | 51 ms | 100 ms |
| 14 s | 65 ms | 75 ms | 277 ms |
| 17–21 s, real voice | 79–85 ms | 105–113 ms | 199–313 ms |
| 29 s | 100 ms | 151 ms | 450 ms |

Accuracy on the technical terms in the clips:

| | Parakeet v2 | Parakeet Ultra | Apple SpeechAnalyzer |
| --- | --- | --- | --- |
| Redis | ✓ | "redisc" | ✓ |
| Kubernetes | ✓ | ✓ | "Cubernates" |
| PostgreSQL | ✓ | ✓ | "post-GerSQL" |
| TypeScript | ✓ | ✓ | "type script" |

Published benchmarks point the same way. On LibriSpeech, Parakeet v2 scores 2.0% WER on clean speech and 3.4% on noisy speech. Apple's SpeechAnalyzer scores 2.1% and 4.6%, and Whisper Small 3.7% and 8.0% ([Lyonesse](https://lyonesse.app/blog/parakeet-moss-apple-speech-benchmark.html)).

## Why not Whisper

Whisper covers 99 languages, but on Apple Silicon it is slower and less accurate on English than Parakeet. Whisper large-v3 averages 7.4% WER against Parakeet's 6.3% on the Open ASR Leaderboard, at roughly a twentieth of the throughput ([LocalAimaster](https://localaimaster.com/blog/best-local-speech-to-text-models)). For dictation, where every take is short and waited on, that gap is the whole experience.

## Neural Engine or GPU

FluidAudio's own notes found the GPU slightly faster for Parakeet v3 on an M4 Pro. On an M4 Max the Neural Engine won for every model:

- About 4× faster for Parakeet Ultra's int8 encoder.
- About 25% faster for v2.

alo uses the Neural Engine. To compare on your own Mac: `yap transcribe <file> --runs 5 --compute gpu` against `--compute ane`.

## The options in alo

| Model | Languages | Download | Pick it when |
| --- | --- | --- | --- |
| `parakeet-v2` | English | 450 MB | You dictate in English (default) |
| `parakeet-ultra` | 25 European languages | 630 MB | You dictate in another European language |
| `parakeet-v3` | 25 European languages | 480 MB | You want the original multilingual release |
| `parakeet-unified` | English | 600 MB | You want to try NVIDIA's newer unified model |

None of them cover Hindi, Chinese, Japanese or Korean. Parakeet models are licensed CC-BY-4.0 by NVIDIA; Ultra is a post-training by Moondream under the same license.

## Local language models (MLX on GPU vs. Neural Engine)

Makima, dictation polish, Read Aloud rewording, and meeting summaries run strictly **on-device**:

- **Allowed models:** Apple Foundation Models (on-device iPhone/Mac) and local open-weight models on your paired Mac (`Qwen 3.5 0.8B`, `Gemma 4 E2B`, or `LFM 2.5 8B-A1B` via `yap-mlx`, with `LFM 2.5 1.2B` GGUF fallback).
- **What Auto runs:** one engine serves every feature. While Dictation Polish is on, Auto prefers `Gemma 4 E2B` over heavier downloaded models, because it answers quickly enough for key-up and stays in memory longer between takes. With polish off, Auto runs the strongest downloaded model that fits. A model you pick yourself is always used.
- **Never external cloud LLMs:** alo does not call external LLM APIs and will not add cloud or BYOK escalation toggles.

### Images and audio

`yap-mlx` also reads images (`Gemma 4`, `Qwen 3.5`) and short audio clips (`Gemma 4 E2B`; E4B has the same encoder but is untested) with weights that are already in the text download. `POST /v1/chat/completions` takes these OpenAI-style parts in a user message:

- `image_url` with a `data:image/…;base64,` URI or a local `file://` path. Up to 4 images of 20 MB.
- `input_audio` with base64 `data`, or `audio_url` with a data URI or local path. Up to 4 clips of 30 s; longer clips are refused, not cut.

Rules: Privacy Lock refuses every such request (HTTP 423) and stops a running answer. Remote URLs are never fetched. Local files must be inside `~/Library/Application Support/yap` or a `--media-root` folder. Live dictation requests (`request_group`, `draft_hint`) cannot carry media, and a media answer hands the GPU to a waiting dictation between two tokens.

Memory: the language weights are shared with the text model. The encoders load on first use (E2B: about 335 MB for vision, 611 MB for audio) and are dropped after 15 s without requests, so dictation alone costs what it did before. Gemma 4's audio encoder lives in `native/mlx-llm/Sources/yap-mlx/Multimodal`, because `mlx-swift-lm` 3.33.0 does not connect it to Gemma 4 E2B yet.

### Local image models

Album covers and Speak-an-Image use the model picked in Settings → Models. All of them are pure Swift on MLX in `yap-mlx`, and nothing is downloaded until you ask for it.

| `--image-model` | Download | Steps (cover / spoken) | Recommended memory | License |
| --- | --- | --- | --- | --- |
| `flux2-klein-4b` | 4.6 GB | 2 / 4 | 8 GB | Apache 2.0 (default) |
| `z-image-turbo` | 5.9 GB | 8 / 8 | 16 GB | Apache 2.0 |
| `flux3-klein` | 5.3 GB | 4 / 4 | 16 GB | BFL License: not open source, commercial use is limited |
| `sensenova-u16` | 11.8 GB | 4 / 4 | 24 GB | Apache 2.0 |

Settings shows a size warning for SenseNova U1.6 8B, and only its own Download button fetches it. It has no VAE and no separate text encoder: one half of the network reads the prompt and the other draws pixels, in tiles of 32×32. Sizes that aren't multiples of 32 are drawn slightly larger and cropped to the middle. On an M1 Max a 512×512 picture takes about 4.4 s and peaks at 10.9 GB with the model kept loaded, or 6.2 GB when `--generate-image` loads one half at a time.

Every prompt goes through the same non-human guardrail, whichever model draws. To add a model, follow `LocalImageModelID` in `native/mlx-llm/Sources/YapMLXCore/ImageModelCatalog.swift` and `ImagePipeline.swift`, then mirror it in `LocalImageModelChoice`. The Z-Image and FLUX.3 ports follow [mflux](https://github.com/filipstrand/mflux) (MIT).

### Why local LLMs stay on MLX (GPU) instead of the Neural Engine (ANE)

We evaluated running `Gemma 4 E2B` on the Apple Neural Engine (CoreML/ANE) vs. keeping it on MLX (GPU). While ANE benchmarks show faster prompt prefill (~1.8× faster reading long prompts), lower peak RAM (~1.2 GB vs. ~3.0 GB), and lower CPU overhead, alo **intentionally keeps local LLMs on MLX (GPU)** and reserves the ANE for speech/audio:

1. **Zero contention with live dictation:** alo reserves the Neural Engine for latency-critical speech and audio models (`Parakeet TDT`, `SenseVoice`, `Gradium Phonon`, `yap-formatter-65m`, `yap-repair-22m`) and even warms the ANE during the 150 ms key-release tail. Keeping multi-billion-parameter LLM inference on the GPU means live dictation, ambient transcription, and local LLM work can run concurrently without fighting over the ANE.
2. **~2× faster interactive token generation:** MLX on GPU is roughly 2× faster at writing tokens (~105 tok/s vs. ~58 tok/s on ANE). For interactive dictation polish, Read Aloud streaming, and Makima answers, token-generation speed dominates perceived latency.
3. **Idle memory is already reclaimed:** `yap-mlx` automatically exits when idle so its unified memory returns to macOS, minimizing the GPU RAM advantage of ANE in day-to-day use.

Only revisit ANE LLM execution if it is strictly gated to idle/non-dictation background work (such as long-context prefill) without adding contention or complexity to the live capture path.
