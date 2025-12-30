# Continuum Sync para CrossPoint

Sincroniza progresso entre X4 e servidor Continuum.

## Setup

1. Edite ContinuumConfig.h com seu server URL e token
2. Execute: .\apply-patches.ps1
3. Adicione ao platformio.ini:
   build_flags = -DCONTINUUM_ENABLED
   lib_deps = bblanchon/ArduinoJson@^6.21.0
4. Compile: pio run --target upload

## Gerar token seguro

openssl rand -hex 32

## Desabilitar

Comente no platformio.ini:
; build_flags = -DCONTINUUM_ENABLED
