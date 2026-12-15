#!/usr/bin/env bash

# 署名証明書（p12）を一時キーチェーンへ読み込み、配布に使う証明書と同じものか確かめる。
# p12 とパスワードは環境変数 SIGNING_CERT_P12_BASE64 / SIGNING_CERT_PASSWORD で受け取り、表示しない。

set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "使い方: $0 <keychain-path>" >&2
  exit 64
fi

keychain_path="$1"

for variable_name in SIGNING_CERT_P12_BASE64 SIGNING_CERT_PASSWORD; do
  if [[ -z "${!variable_name:-}" ]]; then
    echo "署名証明書の環境変数が未設定です: $variable_name" >&2
    exit 64
  fi
done

script_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=Scripts/lib/release-config.sh
source "$script_directory/lib/release-config.sh"

signing_identity="${FLOATPEEK_SIGNING_IDENTITY_NAME:-FloatPeek Code Signing}"
expected_sha256="$(tr '[:upper:]' '[:lower:]' <<<"$FLOATPEEK_SIGNING_CERTIFICATE_SHA256")"
if [[ ! "$expected_sha256" =~ ^[0-9a-f]{64}$ ]]; then
  echo "release-config.sh の FLOATPEEK_SIGNING_CERTIFICATE_SHA256 が SHA-256 の形式ではありません。" >&2
  exit 65
fi

temporary_directory="$(mktemp -d "${TMPDIR:-/tmp}/floatpeek-signing.XXXXXX")"
trap 'rm -rf "$temporary_directory"' EXIT
certificate_path="$temporary_directory/signing.p12"

printf '%s' "$SIGNING_CERT_P12_BASE64" | base64 --decode > "$certificate_path"

keychain_password="$(uuidgen)"
security create-keychain -p "$keychain_password" "$keychain_path"
security set-keychain-settings -lut 3600 "$keychain_path"
security unlock-keychain -p "$keychain_password" "$keychain_path"
security import "$certificate_path" \
  -k "$keychain_path" \
  -P "$SIGNING_CERT_PASSWORD" \
  -T /usr/bin/codesign
security set-key-partition-list \
  -S apple-tool:,apple: \
  -s -k "$keychain_password" \
  "$keychain_path" > /dev/null

existing_keychains=()
while IFS= read -r keychain_line; do
  keychain_line="${keychain_line#"${keychain_line%%[![:space:]]*}"}"
  keychain_line="${keychain_line#\"}"
  keychain_line="${keychain_line%\"}"
  if [[ -n "$keychain_line" && "$keychain_line" != "$keychain_path" ]]; then
    existing_keychains+=("$keychain_line")
  fi
done < <(security list-keychains -d user)
security list-keychains -d user -s "$keychain_path" "${existing_keychains[@]}"

identity_count="$(
  security find-identity -v -p codesigning "$keychain_path" |
    grep -Fc "\"$signing_identity\"" || true
)"
if [[ "$identity_count" != "1" ]]; then
  echo "署名証明書 $signing_identity を 1 つだけ読み込めません（見つかった数: $identity_count）。" >&2
  exit 65
fi

# 証明書の名前だけでなく、中身（フィンガープリント）が配布済みのものと同じか確かめる
security find-certificate -c "$signing_identity" -p "$keychain_path" > "$temporary_directory/signing.pem"
actual_sha256="$(
  openssl x509 -in "$temporary_directory/signing.pem" -outform der |
    shasum -a 256 |
    awk '{print $1}'
)"
if [[ "$actual_sha256" != "$expected_sha256" ]]; then
  echo "署名証明書が配布に使ってきたものと違います。" >&2
  echo "  期待: $expected_sha256" >&2
  echo "  実際: $actual_sha256" >&2
  echo "証明書を差し替えると、利用者の画面収録の許可が引き継がれません。" >&2
  exit 65
fi

echo "署名証明書を確認しました: $signing_identity ($actual_sha256)"
