#!/usr/bin/env bash
# Sinh lại spec/vectors/*.json từ client THẬT. Chạy khi đổi HelperService/TranslationService hoặc thêm ca vào spec/gen.
set -euo pipefail
cd "$(dirname "$0")/../../client"
TZ=UTC npx vitest run --config ../saola-native/spec/vitest.config.mjs
