#pragma once

#ifndef CONTINUUM_CONFIG_H
#define CONTINUUM_CONFIG_H

#define CONTINUUM_SERVER_URL "http://192.168.1.100:8000"
#define CONTINUUM_API_TOKEN "CHANGE_ME_GENERATE_A_SECURE_TOKEN"
#define CONTINUUM_HTTP_TIMEOUT 10000
#define CONTINUUM_JSON_BUFFER_SIZE 512
#define CONTINUUM_DEBUG 1

#if CONTINUUM_DEBUG
  #define CONTINUUM_LOG(fmt, ...) Serial.printf("[%lu] [CONTINUUM] " fmt "\n", millis(), ##__VA_ARGS__)
#else
  #define CONTINUUM_LOG(fmt, ...)
#endif

#endif
