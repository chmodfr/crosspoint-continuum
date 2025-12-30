# Patches para CrossPoint

## EpubReaderActivity.cpp

No topo, apos includes:

#ifdef CONTINUUM_ENABLED
#include "continuum/ContinuumSync.h"
#endif

Apos salvar progress.bin (linha ~370):

#ifdef CONTINUUM_ENABLED
ContinuumSync::markDirty(epub->getCachePath());
#endif

## platformio.ini

build_flags = -DCONTINUUM_ENABLED
lib_deps = bblanchon/ArduinoJson@^6.21.0
