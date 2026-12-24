#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include "pingvela_core.h"

static char *utf8(JNIEnv *env, jbyteArray input) {
    if (!input || (*env)->ExceptionCheck(env)) return NULL;
    jsize n = (*env)->GetArrayLength(env, input);
    char *value = calloc((size_t)n+1, 1);
    if (!value) return NULL;
    (*env)->GetByteArrayRegion(env, input, 0, n, (jbyte*)value);
    if ((*env)->ExceptionCheck(env) || memchr(value, 0, n)) { free(value); return NULL; }
    return value;
}

JNIEXPORT jlong JNICALL Java_io_pingvela_storage_EncryptedHistory_open(
    JNIEnv *env, jclass type, jbyteArray path, jbyteArray account, jbyteArray key) {
    if (!key || (*env)->GetArrayLength(env,key)!=32 || pv_core_abi_version()!=1) return 0;
    char *p = utf8(env,path), *a = utf8(env,account);
    PvCore *core = NULL;
    if (p && a) {
        jbyte *bytes = (*env)->GetByteArrayElements(env,key,NULL);
        if (bytes) {
            pv_core_open(p,a,(const uint8_t *)bytes,&core);
            (*env)->ReleaseByteArrayElements(env,key,bytes,JNI_ABORT);
        }
    }
    free(p);
    free(a);
    return (jlong)(intptr_t)core;
}

JNIEXPORT jbyteArray JNICALL Java_io_pingvela_storage_EncryptedHistory_invoke(
    JNIEnv *env, jclass type, jlong handle, jbyteArray request) {
    char *json = utf8(env,request);
    if (!json) return NULL;
    char *result = pv_core_call((PvCore *)(intptr_t)handle,json);
    free(json);
    if (!result) return NULL;
    size_t n = strlen(result);
    jbyteArray response = n > INT32_MAX ? NULL : (*env)->NewByteArray(env,(jsize)n);
    if (response) (*env)->SetByteArrayRegion(env,response,0,(jsize)n,(const jbyte*)result);
    pv_core_free(result);
    return response;
}

JNIEXPORT void JNICALL Java_io_pingvela_storage_EncryptedHistory_release(
    JNIEnv *env, jclass type, jlong handle) {
    pv_core_close((PvCore *)(intptr_t)handle);
}
