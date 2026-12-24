#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// TDLib JSON C ABI. Use UTF-8 byte arrays, not JNI modified UTF-8.
extern void *td_json_client_create(void);
extern void td_json_client_send(void *, const char *);
extern const char *td_json_client_receive(void *, double);
extern const char *td_json_client_execute(void *, const char *);
extern void td_json_client_destroy(void *);

JNIEXPORT jlong JNICALL Java_io_pingvela_local_NativeTd_create(JNIEnv *env, jclass type) {
    td_json_client_execute(NULL, "{\"@type\":\"setLogVerbosityLevel\",\"new_verbosity_level\":0}");
    return (jlong)(intptr_t)td_json_client_create();
}

JNIEXPORT void JNICALL Java_io_pingvela_local_NativeTd_send(JNIEnv *env, jclass type, jlong id, jbyteArray data) {
    jsize n = (*env)->GetArrayLength(env, data);
    char *buf = malloc((size_t)n + 1);
    if (!buf) {
        (*env)->ThrowNew(env, (*env)->FindClass(env, "java/lang/OutOfMemoryError"), "tdjson");
        return;
    }
    (*env)->GetByteArrayRegion(env, data, 0, n, (jbyte *)buf);
    buf[n] = 0;
    if (!(*env)->ExceptionCheck(env)) td_json_client_send((void *)(intptr_t)id, buf);
    free(buf);
}

JNIEXPORT jbyteArray JNICALL Java_io_pingvela_local_NativeTd_receive(JNIEnv *env, jclass type, jlong id) {
    const char *json = td_json_client_receive((void *)(intptr_t)id, 0.25);
    if (!json) return NULL;
    jsize size = (jsize)strlen(json);
    jbyteArray bytes = (*env)->NewByteArray(env, size);
    if (bytes) (*env)->SetByteArrayRegion(env, bytes, 0, size, (const jbyte *)json);
    return bytes;
}

JNIEXPORT void JNICALL Java_io_pingvela_local_NativeTd_destroy(JNIEnv *env, jclass type, jlong id) {
    td_json_client_destroy((void *)(intptr_t)id);
}
