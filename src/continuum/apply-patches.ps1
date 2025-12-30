Write-Host "Aplicando patches..." -ForegroundColor Cyan

$file = "src/activities/EpubReaderActivity.cpp"
if (Test-Path $file) {
    $content = [System.IO.File]::ReadAllText($file)
    
    if ($content -match "CONTINUUM_ENABLED") {
        Write-Host "  Ja patcheado" -ForegroundColor Yellow
    } else {
        $newInclude = @"
#include "CrossPointState.h"

#ifdef CONTINUUM_ENABLED
#include "continuum/ContinuumSync.h"
#endif
"@
        $content = $content -replace '#include "CrossPointState.h"', $newInclude
        
        $newMark = @"
    f.close();
  }

#ifdef CONTINUUM_ENABLED
  ContinuumSync::markDirty(epub->getCachePath());
#endif
"@
        $content = $content -replace '    f\.close\(\);\r?\n  \}', $newMark
        
        [System.IO.File]::WriteAllText($file, $content)
        Write-Host "  Patcheado: $file" -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "Adicione ao platformio.ini:" -ForegroundColor Yellow
Write-Host "  build_flags = -DCONTINUUM_ENABLED" -ForegroundColor Cyan
Write-Host "  lib_deps = bblanchon/ArduinoJson@^6.21.0" -ForegroundColor Cyan
