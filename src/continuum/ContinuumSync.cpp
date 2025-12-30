#include "ContinuumSync.h"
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
