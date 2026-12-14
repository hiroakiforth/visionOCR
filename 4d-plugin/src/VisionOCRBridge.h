// Swift (PluginBridge.swift) の @_cdecl 関数
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// cmd: 1=ocr 2=faces 3=objects 4=barcode 5=symbologies
// 戻り値: malloc された NUL 終端 UTF-16 JSON。vocr_free で解放。
uint16_t* vocr_run(int32_t cmd, const uint16_t* path, int32_t pathLen, const uint16_t* opts, int32_t optsLen);
void vocr_free(uint16_t* p);
// 待ち合わせ中に呼ぶ 4D の yield 関数 (PA_YieldAbsolute) を登録する
void vocr_set_yield(void (*f)(void));
#ifdef __cplusplus
}
#endif
