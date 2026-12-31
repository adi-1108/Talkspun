// The dictation cleanup model as a C library. See engine.cpp.
#ifndef TALKSPUN_STUDENT_ENGINE_H
#define TALKSPUN_STUDENT_ENGINE_H
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif
typedef struct student student;
// NULL on failure (missing or damaged weights). Never throws, never exits.
student *student_open(const char *weights_path);
// Cleans one dictated text (UTF-8, may contain any bytes, not NUL-terminated).
// Returns a pointer to the result and sets *out_len, or NULL on failure. The pointer belongs
// to the student and stays valid until the next call with the same student. Not thread-safe per object.
// Text containing \r or \n, longer than 65536 bytes or longer than 512 words and marks is returned unchanged.
const char *student_clean(student *s, const char *text, size_t len, size_t *out_len);
void student_close(student *s);
#ifdef __cplusplus
}
#endif
#endif
