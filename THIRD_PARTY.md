# Third-party components · VoiceShadows 1.9

The source archive contains the app, scripts and tests, including the existing LibriVox MP3 stress-test fixture. The [MIT license](LICENSE) covers VoiceShadows code. Runtime setup fetches separate components. No Python environment, FFmpeg executable or model weights are shipped in the source release.

Both MLX Community model cards, [bf16](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-Base-bf16) and [8bit](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-Base-8bit), list Apache-2.0. Check the revision in [setup.sh](runtime/setup.sh). The local FFmpeg executable reports GPL version 2 or later via `-L`. The imageio-ffmpeg wrapper has a separate BSD license. Review [FFmpeg's distribution notes](https://ffmpeg.org/legal.html) before packaging any binary.

## Installed environment inventory

Sampled on Apple silicon using Python 3.12 and the 50 [pinned packages](runtime/requirements.txt). The following are metadata labels or classifiers. Consult the package license files for bundled third-party code, including numerical and audio libraries. This inventory is not a full binary redistribution audit.

| Installed distribution | Version | Declared license or classifier |
|---|---|---|
| annotated-doc | 0.0.7 | MIT |
| annotated-types | 0.8.0 | MIT |
| anyio | 4.16.0 | MIT |
| certifi | 2026.11.20 | MPL-2.0 |
| cffi | 2.1.1 | MIT-0 |
| charset-normalizer | 3.5.3 | MIT |
| click | 8.5.1 | BSD-3-Clause |
| filelock | 4.6.1 | MIT |
| fsspec | 2026.9.0 | BSD-3-Clause |
| h11 | 0.16.0 | MIT |
| hf-xet | 1.8.2 | Apache-2.0 |
| httpcore2 | 2.18.1 | BSD-3-Clause |
| httpx2 | 2.18.1 | BSD-3-Clause |
| huggingface_hub | 2.6.0 | Apache-2.0 |
| idna | 3.22 | BSD-3-Clause |
| imageio-ffmpeg | 0.8.2 | BSD-2-Clause |
| Jinja2 | 3.1.6 | BSD License |
| kernels | 0.19.1 | Apache-2.0 |
| markdown-it-py | 4.3.0 | MIT License |
| MarkupSafe | 3.0.4 | BSD-3-Clause |
| mdurl | 0.1.2 | MIT License |
| miniaudio | 1.73 | MIT |
| mlx | 0.32.5 | MIT |
| mlx-audio | 0.6.11 | MIT |
| mlx-metal | 0.32.5 | MIT |
| numpy | 2.5.5 | BSD-3-Clause AND 0BSD AND MIT AND Zlib AND CC0-1.0 |
| packaging | 26.4 | Apache-2.0 OR BSD-2-Clause |
| pycparser | 3.12 | BSD-3-Clause |
| pydantic | 2.14.4 | MIT |
| pydantic_core | 2.50.5 | MIT |
| Pygments | 2.21.0 | BSD-2-Clause |
| PyYAML | 6.0.5 | MIT |
| regex | 2026.12.10 | Apache-2.0 AND CNRI-Python |
| requests | 2.34.2 | Apache-2.0 |
| rich | 15.0.0 | MIT |
| safetensors | 0.8.0 | Apache Software License |
| scipy | 1.18.1 | See distribution license and bundled notices |
| sentencepiece | 0.2.3 | Apache-2.0 |
| shellingham | 1.5.4 | ISC License |
| sounddevice | 0.5.6 | MIT |
| soundfile | 0.14.0 | BSD 3-Clause License |
| tokenizers | 0.23.3 | Apache Software License |
| tomlkit | 0.15.3 | MIT |
| tqdm | 4.70.1 | MPL-2.0 AND MIT |
| transformers | 5.27.1 | Apache 2.0 License |
| truststore | 0.10.5 | MIT |
| typer | 0.29.3 | MIT |
| typing-inspection | 0.4.5 | MIT |
| typing_extensions | 4.16.0 | PSF-2.0 |
| urllib3 | 2.8.1 | MIT |
