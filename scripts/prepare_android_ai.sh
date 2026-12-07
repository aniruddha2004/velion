#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
downloads="${1:-$root/android/app/build/ai-downloads}"
mkdir -p "$downloads"
downloads="$(cd "$downloads" && pwd)"

runtime=llama-b13006-bin-android-arm64.tar.gz
model=Qwen3.5-0.8B-Q4_K_M.gguf
runtime_url="https://github.com/ggml-org/llama.cpp/releases/download/b13006/$runtime"
model_url="https://huggingface.co/axteam/Qwen3.5-0.8B-GGUF/resolve/main/$model"

download_verified() {
  local filename="$1" url="$2" hash="$3"
  if [[ ! -f "$downloads/$filename" ]]; then
    curl --fail --location --retry 2 "$url" -o "$downloads/$filename.partial"
    mv "$downloads/$filename.partial" "$downloads/$filename"
  fi
  printf '%s  %s\n' "$hash" "$downloads/$filename" | sha256sum --check
}

download_verified "$runtime" "$runtime_url" 375df57bf9f20b9b7e2842d4834ca88e8db3709a61e4efccb28855ae216a9cb1
download_verified "$model" "$model_url" b4e71cb32694733ba40c69e595a0524dfbc2cabe3c28fb7fef99eed4cf8730bf
tar -xzf "$downloads/$runtime" -C "$downloads"

bundle="$root/android/app/bundled-ai"
mkdir -p "$bundle/assets" "$bundle/jniLibs/arm64-v8a"
runtime_dir="$downloads/llama-b13006"
install -m 644 "$downloads/$model" "$bundle/assets/qwen3.5-0.8b-q4_k_m.gguf"
install -m 644 "$runtime_dir/LICENSE" "$bundle/assets/llama.cpp-LICENSE.txt"
install -m 644 "$root/licenses/qwen-APACHE-2.0.txt" "$bundle/assets/qwen-LICENSE.txt"
install -m 755 "$runtime_dir/llama-completion" "$bundle/jniLibs/arm64-v8a/libvelion_completion.so"
for library in libllama-completion-impl.so libllama-common.so libllama.so libggml.so libggml-base.so "$runtime_dir"/libggml-cpu-*.so; do
  install -m 755 "$runtime_dir/${library##*/}" "$bundle/jniLibs/arm64-v8a/"
done
