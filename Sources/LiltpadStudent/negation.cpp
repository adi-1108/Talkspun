// The byte version of QwenBlood.preservesNegation. A wrong 1 can drop a "not"
// from the user's text, so it answers only for ASCII and a few punctuation marks
// and must match unicodePreservesNegation in QwenBlood.swift exactly.
// Check both after any change: tools/QwenBlood/student/v2/route_test/run.sh
#include "negation.h"
#include <array>
#include <cstdint>
#include <cstring>
#include <string_view>

namespace {
using std::string_view;

// Words are letters, digits and apostrophes.
enum Kind : uint8_t { Separator, Part, Wide };

constexpr auto kinds = [] {
  std::array<Kind, 256> k{};
  for (int c = 0; c < 256; ++c)
    k[c] = c >= 128 ? Wide
           : (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                   (c >= '0' && c <= '9') || c == '\''
               ? Part
               : Separator;
  return k;
}();

constexpr char lower(char c) { return c >= 'A' && c <= 'Z' ? c + 32 : c; }

// A run of letters, digits and apostrophes, still in its original bytes.
struct Word {
  const char *begin = nullptr, *end = nullptr;
  size_t size() const { return end - begin; }
};

struct Scanner {
  const char *at, *end;
  bool plain = true;

  // The class of a character above ASCII. All accepted ones take three bytes.
  Kind wide() {
    if (end - at >= 3 && uint8_t(at[0]) == 0xE2 && uint8_t(at[1]) == 0x80)
      switch (uint8_t(at[2])) {
      case 0x99: // right single quote, the typographic apostrophe
        return Part;
      case 0x93: // en dash, em dash, left single quote, double quotes, ellipsis
      case 0x94:
      case 0x98:
      case 0x9C:
      case 0x9D:
      case 0xA6:
        return Separator;
      }
    plain = false;
    return Wide;
  }

  template <Kind kind> void skip() {
    while (at < end) {
      const Kind k = kinds[uint8_t(*at)];
      if (k == kind)
        ++at;
      else if (k == Wide && wide() == kind)
        at += 3;
      else
        return;
    }
  }

  // Stops early on text it cannot judge. The caller checks plain.
  bool next(Word &word) {
    skip<Separator>();
    word.begin = at;
    skip<Part>();
    word.end = at;
    return plain && word.size();
  }
};

bool startsWith(const char *text, const char *end, string_view literal) {
  if (size_t(end - text) < literal.size())
    return false;
  for (size_t j = 0; j < literal.size(); ++j)
    if (lower(text[j]) != literal[j])
      return false;
  return true;
}

bool is(const Word &word, string_view literal) {
  return word.size() == literal.size() &&
         startsWith(word.begin, word.end, literal);
}

template <size_t N>
int find(const Word &word, const string_view (&list)[N]) {
  for (size_t j = 0; j < N; ++j)
    if (is(word, list[j]))
      return int(j);
  return -1;
}

constexpr string_view terms[] = {"no",      "not", "never",   "none",
                                 "neither", "nor", "without", "cannot"};
constexpr string_view numbers[] = {"one",  "two", "three", "four",
                                   "five", "six", "seven", "eight",
                                   "nine", "ten", "eleven", "twelve"};
constexpr string_view days[] = {"monday", "tuesday",  "wednesday", "thursday",
                                "friday", "saturday", "sunday"};
constexpr string_view ordinary[] = {"is",   "was",  "have",  "has",
                                    "said", "with", "there", "and"};

int term(const Word &word) {
  if (word.size() < 2 || word.size() > 7)
    return -1;
  const char first = lower(*word.begin);
  return first == 'n' || first == 'w' || first == 'c' ? find(word, terms) : -1;
}

// Digits count only while they fit in Swift's Int.
bool number(const Word &word) {
  int64_t value = 0;
  for (const char *p = word.begin; p < word.end; ++p)
    if (*p < '0' || *p > '9' || __builtin_mul_overflow(value, 10, &value) ||
        __builtin_add_overflow(value, *p - '0', &value))
      return find(word, numbers) >= 0;
  return true;
}

// Bytes above 127 inside a word are always a right single quote.
bool contraction(const Word &word) {
  const char *p = word.end;
  if (word.size() < 3 || lower(p[-1]) != 't')
    return false;
  p -= p[-2] == '\'' ? 2 : uint8_t(p[-2]) == 0x99 ? 4 : word.size();
  return p > word.begin && lower(p[-1]) == 'n';
}

bool same(const Word &a, const Word &b) {
  const char *p = a.begin, *q = b.begin;
  while (p < a.end && q < b.end) {
    const bool wideP = *p < 0, wideQ = *q < 0;
    if ((wideP ? '\'' : lower(*p)) != (wideQ ? '\'' : lower(*q)))
      return false;
    p += wideP ? 3 : 1;
    q += wideQ ? 3 : 1;
  }
  return p == a.end && q == b.end;
}

// A clear repair: "four no five", "Monday no Friday", "no I meant", "no wait".
bool repair(const Word &previous, const Word &word, Scanner ahead) {
  Word next, after;
  if (!ahead.next(next))
    return false;
  auto follows = [&](string_view literal) {
    return startsWith(word.begin, ahead.end, literal);
  };
  return (number(previous) && number(next)) ||
         (find(previous, days) >= 0 && find(next, days) >= 0) ||
         follows("no i meant ") || follows("no i mean ") ||
         ((follows("no wait ") || follows("no sorry ")) &&
          find(previous, ordinary) < 0 && ahead.next(after));
}

struct Negatives {
  static constexpr int capacity = 64;
  int total = 0, used = 0, counts[std::size(terms)] = {};
  struct {
    Word word;
    int count;
  } contractions[capacity]; // distinct words ending in n't

  int find(const Word &word) const {
    int j = 0;
    while (j < used && !same(contractions[j].word, word))
      ++j;
    return j;
  }

  // False when the Swift check must decide.
  bool collect(const char *text, size_t size) {
    Scanner scan{text, text + size};
    Word previous;
    for (Word word; scan.next(word); previous = word) {
      if (const int t = term(word); t >= 0) {
        if (t == 0 && previous.begin && repair(previous, word, scan))
          continue;
        ++counts[t];
      } else if (contraction(word)) {
        const int j = find(word);
        if (j == capacity)
          return false;
        if (j == used)
          contractions[used++] = {word, 0};
        ++contractions[j].count;
      } else
        continue;
      ++total;
    }
    return scan.plain;
  }
};
} // namespace

int fv_negation_kept(const char *input, size_t input_len, const char *output,
                     size_t output_len) {
  if (input_len == output_len && !memcmp(input, output, input_len))
    return 1;
  Negatives before;
  if (!before.collect(input, input_len))
    return -1;
  if (!before.total)
    return 1;
  Negatives after;
  if (!after.collect(output, output_len))
    return -1;
  for (size_t t = 0; t < std::size(terms); ++t)
    if (after.counts[t] < before.counts[t])
      return 0;
  for (int j = 0; j < before.used; ++j) {
    const int k = after.find(before.contractions[j].word);
    if (k == after.used ||
        after.contractions[k].count < before.contractions[j].count)
      return 0;
  }
  return 1;
}
