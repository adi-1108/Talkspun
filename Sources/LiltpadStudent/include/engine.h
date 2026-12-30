// Native dictation cleanup as a C library. See engine.cpp.
#ifndef FV_STUDENT_ENGINE_H
#define FV_STUDENT_ENGINE_H
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif
typedef struct fv_student fv_student;
// NULL on failure (missing or damaged weights). Never throws, never exits.
fv_student *fv_student_open(const char *weights_path);
// Cleans one utterance (UTF-8, may contain any bytes, not NUL-terminated).
// Returns a pointer to the result and sets *out_len, or NULL on failure. The pointer belongs
// to the student and stays valid until the next call with the same student. Not thread-safe per object.
// Text containing \r or \n, or longer than 65536 bytes, is returned unchanged, like the framed worker does.
const char *fv_student_clean(fv_student *s, const char *text, size_t len, size_t *out_len);
void fv_student_close(fv_student *s);
#ifdef __cplusplus
}
#endif
#endif
