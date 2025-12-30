# setup-crosspoint-continuum-v2.ps1
# CrossPoint + Continuum Sync Setup (v2)

param(
    [string]$ServerUrl = "http://192.168.1.100:8000",
    [string]$ApiToken = "CHANGE_ME_GENERATE_A_SECURE_TOKEN"
)

Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "  CrossPoint + Continuum Sync Setup v2" -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""

if (-not (Test-Path "platformio.ini")) {
    Write-Host "[ERRO] Execute na raiz do CrossPoint!" -ForegroundColor Red
    exit 1
}

Write-Host "[OK] Detectado repositorio CrossPoint" -ForegroundColor Green

# ============================================
# 0. Git setup
# ============================================
Write-Host ""
Write-Host "=== 0/8 Configurando Git ===" -ForegroundColor Yellow

$upstreamExists = git remote | Select-String "upstream"
if (-not $upstreamExists) {
    git remote add upstream https://github.com/crichardson332/crosspoint.git
    Write-Host "  Adicionado remote upstream" -ForegroundColor Green
}

$continuumExists = git branch | Select-String "continuum"
if (-not $continuumExists) {
    git checkout -b continuum
    Write-Host "  Criada branch continuum" -ForegroundColor Green
} else {
    git checkout continuum 2>$null
    Write-Host "  Branch continuum ativa" -ForegroundColor Gray
}

# ============================================
# 1. GitHub Actions
# ============================================
Write-Host ""
Write-Host "=== 1/8 Criando GitHub Actions ===" -ForegroundColor Yellow

$workflowDir = ".github/workflows"
New-Item -ItemType Directory -Path $workflowDir -Force | Out-Null

$syncWorkflow = "name: Sync Upstream

on:
  schedule:
    - cron: '0 6 * * *'
  workflow_dispatch:

jobs:
  sync:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          ref: main
          fetch-depth: 0
      - run: |
          git config user.name GitHub-Actions
          git config user.email actions@github.com
          git remote add upstream https://github.com/crichardson332/crosspoint.git || true
          git fetch upstream
          git merge upstream/main --no-edit
          git push origin main
"

[System.IO.File]::WriteAllText("$workflowDir/sync-upstream.yml", $syncWorkflow, [System.Text.Encoding]::UTF8)
Write-Host "  Criado: $workflowDir/sync-upstream.yml" -ForegroundColor Green

# ============================================
# 2. Pasta continuum
# ============================================
Write-Host ""
Write-Host "=== 2/8 Criando src/continuum ===" -ForegroundColor Yellow

$continuumDir = "src/continuum"
New-Item -ItemType Directory -Path $continuumDir -Force | Out-Null
Write-Host "  Criado: $continuumDir" -ForegroundColor Green

# ============================================
# 3. ContinuumConfig.h
# ============================================
Write-Host ""
Write-Host "=== 3/8 Criando ContinuumConfig.h ===" -ForegroundColor Yellow

$configContent = "#pragma once

#ifndef CONTINUUM_CONFIG_H
#define CONTINUUM_CONFIG_H

#define CONTINUUM_SERVER_URL `"$ServerUrl`"
#define CONTINUUM_API_TOKEN `"$ApiToken`"
#define CONTINUUM_HTTP_TIMEOUT 10000
#define CONTINUUM_JSON_BUFFER_SIZE 512
#define CONTINUUM_DEBUG 1

#if CONTINUUM_DEBUG
  #define CONTINUUM_LOG(fmt, ...) Serial.printf(`"[%lu] [CONTINUUM] `" fmt `"\n`", millis(), ##__VA_ARGS__)
#else
  #define CONTINUUM_LOG(fmt, ...)
#endif

#endif
"

[System.IO.File]::WriteAllText("$continuumDir/ContinuumConfig.h", $configContent, [System.Text.Encoding]::UTF8)
Write-Host "  Criado: $continuumDir/ContinuumConfig.h" -ForegroundColor Green

# ============================================
# 4. ContinuumSync.h
# ============================================
Write-Host ""
Write-Host "=== 4/8 Criando ContinuumSync.h ===" -ForegroundColor Yellow

$headerContent = "#pragma once

#ifndef CONTINUUM_SYNC_H
#define CONTINUUM_SYNC_H

#include <string>
#include <vector>

namespace ContinuumSync {

struct BookProgress {
    char bookHash[17];
    uint16_t spineIndex;
    uint16_t pageNumber;
    uint32_t rev;
    uint8_t dirty;
    float percentage;
};

void init();
void markDirty(const std::string& cachePath);
bool syncAll();
bool syncBook(const std::string& cachePath);

std::string getBookHash(const std::string& cachePath);
BookProgress readLocalProgress(const std::string& cachePath);
bool saveSyncMeta(const std::string& cachePath, const BookProgress& progress);
BookProgress readSyncMeta(const std::string& cachePath);

int getServerRev(const std::string& bookHash);
bool pullProgress(const std::string& bookHash, BookProgress& out);
bool pushProgress(const std::string& bookHash, const BookProgress& progress);

}

#endif
"

[System.IO.File]::WriteAllText("$continuumDir/ContinuumSync.h", $headerContent, [System.Text.Encoding]::UTF8)
Write-Host "  Criado: $continuumDir/ContinuumSync.h" -ForegroundColor Green

# ============================================
# 5. ContinuumSync.cpp
# ============================================
Write-Host ""
Write-Host "=== 5/8 Criando ContinuumSync.cpp ===" -ForegroundColor Yellow

$cppContent = '#include "ContinuumSync.h"
#include "ContinuumConfig.h"

#include <HTTPClient.h>
#include <WiFi.h>
#include <SDCardManager.h>
#include <ArduinoJson.h>

namespace ContinuumSync {

static std::vector<std::string> dirtyBooks;
static bool initialized = false;

static void addAuthHeaders(HTTPClient& http) {
    http.addHeader("Authorization", "Bearer " CONTINUUM_API_TOKEN);
    http.addHeader("Content-Type", "application/json");
}

void init() {
    if (initialized) return;
    CONTINUUM_LOG("Init - Server: %s", CONTINUUM_SERVER_URL);
    dirtyBooks.clear();
    initialized = true;
}

void markDirty(const std::string& cachePath) {
    if (!initialized) init();
    
    for (const auto& path : dirtyBooks) {
        if (path == cachePath) return;
    }
    
    BookProgress progress = readLocalProgress(cachePath);
    progress.rev++;
    progress.dirty = 1;
    
    if (saveSyncMeta(cachePath, progress)) {
        dirtyBooks.push_back(cachePath);
        CONTINUUM_LOG("Dirty: %s rev=%u", cachePath.c_str(), progress.rev);
    }
}

bool syncAll() {
    if (!initialized) init();
    if (WiFi.status() != WL_CONNECTED) {
        CONTINUUM_LOG("WiFi nao conectado");
        return false;
    }
    
    CONTINUUM_LOG("Sync %d livros...", dirtyBooks.size());
    
    std::vector<std::string> synced;
    for (const auto& path : dirtyBooks) {
        if (syncBook(path)) synced.push_back(path);
    }
    
    for (const auto& path : synced) {
        dirtyBooks.erase(std::remove(dirtyBooks.begin(), dirtyBooks.end(), path), dirtyBooks.end());
    }
    
    CONTINUUM_LOG("Sync OK: %d/%d", synced.size(), synced.size() + dirtyBooks.size());
    return true;
}

bool syncBook(const std::string& cachePath) {
    BookProgress local = readSyncMeta(cachePath);
    if (local.bookHash[0] == 0) {
        std::string hash = getBookHash(cachePath);
        if (hash.empty()) return false;
        strncpy(local.bookHash, hash.c_str(), 16);
        local.bookHash[16] = 0;
    }
    
    int serverRev = getServerRev(local.bookHash);
    CONTINUUM_LOG("local=%u server=%d", local.rev, serverRev);
    
    if (serverRev == -1) {
        if (pushProgress(local.bookHash, local)) {
            local.dirty = 0;
            saveSyncMeta(cachePath, local);
            return true;
        }
        return false;
    }
    
    if (serverRev < -1) return false;
    
    if ((uint32_t)serverRev > local.rev) {
        BookProgress remote;
        if (pullProgress(local.bookHash, remote)) {
            FsFile f;
            std::string progressPath = cachePath + "/progress.bin";
            if (SdMan.openFileForWrite("CSYNC", progressPath.c_str(), f)) {
                uint8_t data[4];
                data[0] = remote.spineIndex & 0xFF;
                data[1] = (remote.spineIndex >> 8) & 0xFF;
                data[2] = remote.pageNumber & 0xFF;
                data[3] = (remote.pageNumber >> 8) & 0xFF;
                f.write(data, 4);
                f.close();
                remote.dirty = 0;
                strncpy(remote.bookHash, local.bookHash, 17);
                saveSyncMeta(cachePath, remote);
                return true;
            }
        }
        return false;
    }
    
    if (local.rev > (uint32_t)serverRev) {
        if (pushProgress(local.bookHash, local)) {
            local.dirty = 0;
            saveSyncMeta(cachePath, local);
            return true;
        }
        return false;
    }
    
    local.dirty = 0;
    saveSyncMeta(cachePath, local);
    return true;
}

std::string getBookHash(const std::string& cachePath) {
    size_t pos = cachePath.find("epub_");
    if (pos == std::string::npos) return "";
    return cachePath.substr(pos + 5, 16);
}

BookProgress readLocalProgress(const std::string& cachePath) {
    BookProgress progress = {};
    FsFile f;
    std::string path = cachePath + "/progress.bin";
    if (SdMan.openFileForRead("CSYNC", path.c_str(), f)) {
        uint8_t data[4];
        if (f.read(data, 4) == 4) {
            progress.spineIndex = data[0] | (data[1] << 8);
            progress.pageNumber = data[2] | (data[3] << 8);
        }
        f.close();
    }
    std::string hash = getBookHash(cachePath);
    strncpy(progress.bookHash, hash.c_str(), 16);
    progress.bookHash[16] = 0;
    return progress;
}

bool saveSyncMeta(const std::string& cachePath, const BookProgress& progress) {
    FsFile f;
    std::string path = cachePath + "/continuum.bin";
    if (!SdMan.openFileForWrite("CSYNC", path.c_str(), f)) return false;
    f.write((uint8_t*)progress.bookHash, 17);
    f.write((uint8_t*)&progress.spineIndex, 2);
    f.write((uint8_t*)&progress.pageNumber, 2);
    f.write((uint8_t*)&progress.rev, 4);
    f.write(&progress.dirty, 1);
    f.close();
    return true;
}

BookProgress readSyncMeta(const std::string& cachePath) {
    BookProgress progress = {};
    FsFile f;
    std::string path = cachePath + "/continuum.bin";
    if (SdMan.openFileForRead("CSYNC", path.c_str(), f)) {
        f.read((uint8_t*)progress.bookHash, 17);
        f.read((uint8_t*)&progress.spineIndex, 2);
        f.read((uint8_t*)&progress.pageNumber, 2);
        f.read((uint8_t*)&progress.rev, 4);
        f.read(&progress.dirty, 1);
        f.close();
    } else {
        progress = readLocalProgress(cachePath);
        progress.rev = 0;
        progress.dirty = 0;
    }
    return progress;
}

int getServerRev(const std::string& bookHash) {
    if (WiFi.status() != WL_CONNECTED) return -2;
    
    HTTPClient http;
    std::string url = std::string(CONTINUUM_SERVER_URL) + "/api/books/" + bookHash + "/progress";
    http.begin(url.c_str());
    http.setTimeout(CONTINUUM_HTTP_TIMEOUT);
    addAuthHeaders(http);
    
    int code = http.GET();
    if (code == 200) {
        StaticJsonDocument<CONTINUUM_JSON_BUFFER_SIZE> doc;
        deserializeJson(doc, http.getString());
        int rev = doc["rev"] | -2;
        http.end();
        return rev;
    }
    http.end();
    return (code == 404) ? -1 : -2;
}

bool pullProgress(const std::string& bookHash, BookProgress& out) {
    if (WiFi.status() != WL_CONNECTED) return false;
    
    HTTPClient http;
    std::string url = std::string(CONTINUUM_SERVER_URL) + "/api/books/" + bookHash + "/progress";
    http.begin(url.c_str());
    http.setTimeout(CONTINUUM_HTTP_TIMEOUT);
    addAuthHeaders(http);
    
    if (http.GET() == 200) {
        StaticJsonDocument<CONTINUUM_JSON_BUFFER_SIZE> doc;
        deserializeJson(doc, http.getString());
        out.rev = doc["rev"] | 0;
        out.percentage = doc["percentage"] | 0.0f;
        out.spineIndex = doc["position"]["chapter_index"] | 0;
        out.pageNumber = doc["position"]["page"] | 0;
        http.end();
        return true;
    }
    http.end();
    return false;
}

bool pushProgress(const std::string& bookHash, const BookProgress& progress) {
    if (WiFi.status() != WL_CONNECTED) return false;
    
    HTTPClient http;
    std::string url = std::string(CONTINUUM_SERVER_URL) + "/api/books/" + bookHash + "/progress";
    http.begin(url.c_str());
    http.setTimeout(CONTINUUM_HTTP_TIMEOUT);
    addAuthHeaders(http);
    
    StaticJsonDocument<CONTINUUM_JSON_BUFFER_SIZE> doc;
    doc["schema_version"] = 1;
    doc["book_id"] = bookHash;
    doc["rev"] = progress.rev;
    doc["percentage"] = progress.percentage;
    doc["last_device"] = "x4";
    doc["position"]["chapter_index"] = progress.spineIndex;
    doc["position"]["page"] = progress.pageNumber;
    
    String payload;
    serializeJson(doc, payload);
    
    int code = http.POST(payload);
    http.end();
    return (code == 200 || code == 201);
}

}
'

[System.IO.File]::WriteAllText("$continuumDir/ContinuumSync.cpp", $cppContent, [System.Text.Encoding]::UTF8)
Write-Host "  Criado: $continuumDir/ContinuumSync.cpp" -ForegroundColor Green

# ============================================
# 6. Patches dir
# ============================================
Write-Host ""
Write-Host "=== 6/8 Criando patches ===" -ForegroundColor Yellow

$patchDir = "$continuumDir/patches"
New-Item -ItemType Directory -Path $patchDir -Force | Out-Null

$instructions = "# Patches para CrossPoint

## EpubReaderActivity.cpp

No topo, apos includes:

#ifdef CONTINUUM_ENABLED
#include `"continuum/ContinuumSync.h`"
#endif

Apos salvar progress.bin (linha ~370):

#ifdef CONTINUUM_ENABLED
ContinuumSync::markDirty(epub->getCachePath());
#endif

## platformio.ini

build_flags = -DCONTINUUM_ENABLED
lib_deps = bblanchon/ArduinoJson@^6.21.0
"

[System.IO.File]::WriteAllText("$patchDir/INSTRUCTIONS.md", $instructions, [System.Text.Encoding]::UTF8)
Write-Host "  Criado: $patchDir/INSTRUCTIONS.md" -ForegroundColor Green

# ============================================
# 7. Apply patches script
# ============================================
Write-Host ""
Write-Host "=== 7/8 Criando apply-patches.ps1 ===" -ForegroundColor Yellow

$applyScript = 'Write-Host "Aplicando patches..." -ForegroundColor Cyan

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
        $content = $content -replace ''#include "CrossPointState.h"'', $newInclude
        
        $newMark = @"
    f.close();
  }

#ifdef CONTINUUM_ENABLED
  ContinuumSync::markDirty(epub->getCachePath());
#endif
"@
        $content = $content -replace ''    f\.close\(\);\r?\n  \}'', $newMark
        
        [System.IO.File]::WriteAllText($file, $content)
        Write-Host "  Patcheado: $file" -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "Adicione ao platformio.ini:" -ForegroundColor Yellow
Write-Host "  build_flags = -DCONTINUUM_ENABLED" -ForegroundColor Cyan
Write-Host "  lib_deps = bblanchon/ArduinoJson@^6.21.0" -ForegroundColor Cyan
'

[System.IO.File]::WriteAllText("$continuumDir/apply-patches.ps1", $applyScript, [System.Text.Encoding]::UTF8)
Write-Host "  Criado: $continuumDir/apply-patches.ps1" -ForegroundColor Green

# ============================================
# 8. README
# ============================================
Write-Host ""
Write-Host "=== 8/8 Criando README ===" -ForegroundColor Yellow

$readme = "# Continuum Sync para CrossPoint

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
"

[System.IO.File]::WriteAllText("$continuumDir/README.md", $readme, [System.Text.Encoding]::UTF8)
Write-Host "  Criado: $continuumDir/README.md" -ForegroundColor Green

# ============================================
# Done
# ============================================
Write-Host ""
Write-Host "=============================================" -ForegroundColor Green
Write-Host "  Setup Completo!" -ForegroundColor Green
Write-Host "=============================================" -ForegroundColor Green
Write-Host ""
Write-Host "Proximos passos:" -ForegroundColor Yellow
Write-Host ""
Write-Host "  1. Edite src/continuum/ContinuumConfig.h" -ForegroundColor White
Write-Host "  2. Execute: .\src\continuum\apply-patches.ps1" -ForegroundColor Cyan
Write-Host "  3. Adicione ao platformio.ini:" -ForegroundColor White
Write-Host "     build_flags = -DCONTINUUM_ENABLED" -ForegroundColor Cyan
Write-Host "     lib_deps = bblanchon/ArduinoJson@^6.21.0" -ForegroundColor Cyan
Write-Host "  4. git add . ; git commit -m Add-Continuum ; git push origin continuum" -ForegroundColor Cyan
Write-Host "  5. pio run --target upload" -ForegroundColor Cyan
Write-Host ""