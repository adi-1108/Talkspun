#ifndef TALKSPUN_STUDENT_NEGATION_H
#define TALKSPUN_STUDENT_NEGATION_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Compares the negatives in two UTF-8 texts.
/// 1: every negative in the input is still in the output. 0: at least one was lost.
/// -1: the text holds characters this scanner leaves to the Unicode-aware Swift check.
int student_negation_kept(const char *input, size_t input_len, const char *output, size_t output_len);

#ifdef __cplusplus
}
#endif

#endif
