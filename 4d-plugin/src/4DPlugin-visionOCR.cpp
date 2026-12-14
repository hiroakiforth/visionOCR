/* --------------------------------------------------------------------------------
 #  4DPlugin-visionOCR.cpp
 #  visionOCR (macOS Vision) を 4D コマンドとして公開する。
 #  セレクタ番号 = manifest.json の commands の並び順 (1 始まり)。
 #  実処理はすべて Swift 側 (vocr_run) にあり、ここは 4D との受け渡しだけ。
 # --------------------------------------------------------------------------------*/

#include "4DPluginAPI.h"
#include "VisionOCRBridge.h"
#include <vector>
#include <string.h>

enum {
    kCmd_VisionOCR = 1,
    kCmd_VisionFaces,
    kCmd_VisionObjects,
    kCmd_VisionBarcode,
    kCmd_VisionSymbologies
};

// options (Object) → JSON テキスト (UTF-16)。NULL / 未指定なら空。
static std::vector<PA_Unichar> objectToJSON(PA_ObjectRef obj) {
    std::vector<PA_Unichar> out;
    if (!obj) return out;
    PA_Variable v;
    memset(&v, 0, sizeof(v));
    PA_SetObjectVariable(&v, obj);          // 参照を包むだけ (所有権は 4D のまま)
    PA_Unistring s = PA_JsonStringify(v, 0);
    PA_Unichar* p = PA_GetUnistring(&s);
    PA_long32 n = PA_GetUnistringLength(&s);
    if (p && n > 0) out.assign(p, p + n);
    PA_DisposeUnistring(&s);
    return out;
}

// Swift が返した JSON を 4D の Object / Collection にして返す
static void returnJSON(PA_PluginParameters params, uint16_t* json, bool asCollection) {
    PA_Unistring u = PA_CreateUnistring((PA_Unichar*)json);
    PA_Variable parsed = PA_JsonParse(&u, asCollection ? eVK_Collection : eVK_Object);
    PA_DisposeUnistring(&u);
    if (asCollection) {
        PA_CollectionRef c = PA_GetCollectionVariable(parsed);
        PA_ReturnCollection(params, c ? c : PA_CreateCollection());
    } else {
        PA_ObjectRef o = PA_GetObjectVariable(parsed);
        PA_ReturnObject(params, o ? o : PA_CreateObject());
    }
}

static void hostYield(void);

// Vision xxx(path:T; options:J):J
static void runVisionCommand(PA_PluginParameters params, int cmd) {
    vocr_set_yield(hostYield);
    PA_Unistring* path = PA_GetStringParameter(params, 1);
    PA_Unichar* pathChars = path ? PA_GetUnistring(path) : NULL;
    PA_long32 pathLen = path ? PA_GetUnistringLength(path) : 0;

    std::vector<PA_Unichar> opts = objectToJSON(PA_GetObjectParameter(params, 2));

    // 重い処理は 4D の API に触れずに Swift 側で完結させる
    uint16_t* json = vocr_run(cmd, (const uint16_t*)pathChars, pathLen,
                              opts.empty() ? NULL : (const uint16_t*)opts.data(), (int32_t)opts.size());
    if (json) {
        returnJSON(params, json, false);
        vocr_free(json);
    } else {
        PA_ReturnObject(params, PA_CreateObject());
    }
}

// Vision symbologies:C
static void visionSymbologies(PA_PluginParameters params) {
    uint16_t* json = vocr_run(kCmd_VisionSymbologies, NULL, 0, NULL, 0);
    if (json) {
        returnJSON(params, json, true);
        vocr_free(json);
    } else {
        PA_ReturnCollection(params, PA_CreateCollection());
    }
}

static void hostYield(void) { PA_YieldAbsolute(); }

void PluginMain(PA_long32 selector, PA_PluginParameters params) {
    try {
        switch (selector) {
            case kInitPlugin:
            case kServerInitPlugin:
                vocr_set_yield(hostYield);
                break;
            case kCmd_VisionOCR:
            case kCmd_VisionFaces:
            case kCmd_VisionObjects:
            case kCmd_VisionBarcode:
                runVisionCommand(params, (int)selector);
                break;
            case kCmd_VisionSymbologies:
                visionSymbologies(params);
                break;
            default:
                break;
        }
    } catch (...) {
        // 例外を 4D に漏らさない
    }
}
