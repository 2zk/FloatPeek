#!/usr/bin/env bash

FLOATPEEK_APP_NAME="FloatPeek"
FLOATPEEK_REPOSITORY="2zk/FloatPeek"
FLOATPEEK_ARCHITECTURE="arm64"
FLOATPEEK_MINIMUM_MACOS_VERSION="14.0"

# 配布アプリの署名に使う証明書名。未設定なら ad-hoc 署名（-）にする。
# 同じ証明書で署名し続けると、アップデート後も画面収録の許可が引き継がれる。
FLOATPEEK_SIGNING_IDENTITY="${FLOATPEEK_SIGNING_IDENTITY:--}"

# 配布用の署名証明書（FloatPeek Code Signing）の SHA-256 フィンガープリント（DER 形式の証明書全体）。
# 画面収録の許可は名前ではなく証明書に結び付くため、名前が同じでも別の証明書なら許可は引き継がれない。
# 証明書を作り直した場合は、利用者の許可がやり直しになることを確かめたうえでこの値を更新する。
FLOATPEEK_SIGNING_CERTIFICATE_SHA256="6ae4c86c1227293e82803a0df759f276945d914e1fcbf1c9ffaccd8f9f1270d1"
