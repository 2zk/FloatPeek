#!/usr/bin/env bash

FLOATPEEK_APP_NAME="FloatPeek"
FLOATPEEK_REPOSITORY="2zk/FloatPeek"
FLOATPEEK_ARCHITECTURE="arm64"
FLOATPEEK_MINIMUM_MACOS_VERSION="14.0"

# 配布アプリの署名に使う証明書名。未設定なら ad-hoc 署名（-）にする。
# 同じ証明書で署名し続けると、アップデート後も画面収録の許可が引き継がれる。
FLOATPEEK_SIGNING_IDENTITY="${FLOATPEEK_SIGNING_IDENTITY:--}"
