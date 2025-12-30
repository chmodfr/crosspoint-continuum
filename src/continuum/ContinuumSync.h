#pragma once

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
