#define ACCELERATE_NEW_LAPACK
// Native FVST1 student, second decoder, as a C library.
//
// The network still chooses case, numerals, terminal punctuation and whether a
// spoken repair is real. The decoder limits where those choices can apply:
//   * a word is deleted only as a filler, a stutter, or part of one contiguous
//     repair span that has a cue and a parallel left and right side;
//   * tokens such as URLs, file names, versions and identifiers are copied;
//   * punctuation already in the input is kept and never doubled, except that a
//     full stop becomes a question mark when the word order proves a question.
//
// How it stays fast:
//   * One pass classifies every byte. Tokens then point into the text.
//   * One table lookup per word yields its network id and one bit for every
//     word list the rules use, so a rule tests a mask instead of a string.
//   * The network runs only when its scores can change the text. The first
//     layer adds cached rows, one per (slot, word), instead of multiplying.
//   * That addition rounds differently from the reference arithmetic. A choice
//     closer than nearTie is made again with the reference arithmetic, so the
//     text does not depend on the shortcut.
//
// engine_test/reference.cpp is the plain implementation. Every output must
// match it byte for byte: see check.py, fuzz.cpp and api.cpp there.
#include "engine.h"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>
#ifdef __aarch64__
#include <arm_neon.h>
#endif
using namespace std;

// Used by the plain mode of run.cpp only. Same as fv_student_clean, but \r is
// a space and there is no length limit.
const char *fv_student_clean_line(fv_student *s, const char *text, size_t len,
                                  size_t *out_len);

namespace {
// Development-only builds expose the priors for validation searches.
#ifdef CALIBRATE
double prior(const char *key, double fallback) {
  const char *value = getenv(key);
  return value ? strtod(value, nullptr) : fallback;
}
const double neuralLimit = 8, typedPrior = prior("FV_TYPED", 4),
             strongPrior = prior("FV_STRONG", 3),
             phrasePrior = prior("FV_PHRASE", 1);
#else
constexpr double neuralLimit = 8, typedPrior = 5, strongPrior = 3,
                 phrasePrior = 6;
#endif
constexpr int maxPhrase = 4, maxRetrace = 5, maxTokens = 512;
constexpr size_t maxText = 65536;
// The fast and the reference logits differed by at most 1.1e-5 in 6,000,000
// comparisons. A repair score adds the logs of a few dozen of them at most.
constexpr float nearTie = 1e-3f;
constexpr double nearRepair = 1e-2;

// Closed word classes, one bit each.
enum : uint64_t {
  Big = 1ull << 0,
  Calendar = 1ull << 1,
  Determiner = 1ull << 2,
  Preposition = 1ull << 3,
  Pronoun = 1ull << 4,
  Object = 1ull << 5,
  Conjunction = 1ull << 6,
  Auxiliary = 1ull << 7,
  Modal = 1ull << 8,
  Subordinator = 1ull << 9,
  Emphatic = 1ull << 10,
  Courtesy = 1ull << 11,
  Filler = 1ull << 12,
  Stutter = 1ull << 13,
  WasWere = 1ull << 14,
  HasHave = 1ull << 15,
  WhoThatOne = 1ull << 16,
  Participle = 1ull << 17,
  CueStart = 1ull << 18,
  Giving = 1ull << 19,
  BeforeNo = 1ull << 20,
  AfterNo = 1ull << 21,
  BeforeSorry = 1ull << 22,
  BeforeI = 1ull << 23,
  NameSlot = 1ull << 24,
  NegatedVerb = 1ull << 25,
  ToPlease = 1ull << 26,
  DoHave = 1ull << 27,
  DoDont = 1ull << 28,
  Causative = 1ull << 29,
  HaveMay = 1ull << 30,
  Inverted = 1ull << 31,
  WhenWhere = 1ull << 32,
  Interrogative = 1ull << 33,
  Article = 1ull << 34,
  Request = 1ull << 35,
  Unproven = 1ull << 36,
  QuestionWord = 1ull << 37,
  Opening = 1ull << 38,
  Subject = 1ull << 39,
  Greeting = 1ull << 40,
  Negative = 1ull << 41,
  Belief = 1ull << 42,
  Promise = 1ull << 43,
  Quantity = 1ull << 44,
  KeyQuestion = 1ull << 45,
  BeforeOne = 1ull << 46,
  AfterOne = 1ull << 47,
  Waiting = 1ull << 48,
  PastVerb = 1ull << 49,
  LetHave = 1ull << 50,
  Restart = 1ull << 51,
  But = 1ull << 52,
  CueSecond = 1ull << 53,
  Function = Determiner | Preposition | Pronoun | Object | Conjunction |
             Auxiliary,
};
struct List {
  uint64_t bit;
  const char *words;
};
constexpr List lists[] = {
    {Big, "thirteen fourteen fifteen sixteen seventeen eighteen nineteen "
          "twenty thirty forty fifty sixty seventy eighty ninety hundred "
          "thousand million"},
    {Calendar, "monday tuesday wednesday thursday friday saturday sunday "
               "january february april june july august september october "
               "november december"},
    {Determiner, "the a an my your our their his her its this that these those "
                 "some any each every another"},
    {Preposition,
     "to of in on at by for from with about into onto over under after before "
     "until till between through during against near beside behind around"},
    {Pronoun, "i you he she it we they i'm i'll i've i'd we're we'll we've "
              "you're you'll they're they'll he's she's it's"},
    {Object, "me us him her them it you"},
    {Conjunction,
     "and or but so because if when while although though unless since than as "
     "that which who what where why how whether"},
    {Auxiliary,
     "can could would should will did does do is are was were am be been being "
     "has have had may might must cannot can't couldn't won't wouldn't isn't "
     "aren't wasn't weren't don't doesn't didn't hasn't haven't not"},
    {Modal, "can could would should will must cannot can't might need have"},
    {Subordinator, "if when after before once while although though because "
                   "since unless until as"},
    {Emphatic, "really very so no yes yeah ok okay wait bye go come now please "
               "well never more many much far long had that"},
    {Courtesy, "mr mrs ms dr prof jr sr vs"},
    {Filler, "um uh umm uhh uhm erm"},
    {Stutter, "the a an i we he she they to of and but with from for at my "
              "your our their was were"},
    {WasWere, "was were"},
    {HasHave, "has have"},
    {WhoThatOne, "who that one"},
    {Participle, "already still just never been seen gone"},
    {CueStart, "no actually sorry wait or scratch i make"},
    {Giving, "give gave send sent hand offer offered promise promised ask "
             "asked owe owes owed show showed buy bought bring brought get got "
             "tell told"},
    {BeforeNo, "say says said saying told answered means there's there got get "
               "see saw make makes made take takes need needs want wants"},
    {AfterNo,
     "later sooner earlier longer more less fewer matter one idea problem "
     "problems doubt way need other such good big worries reason thanks thank "
     "comment change changes rush hurry pressure need exceptions excuses "
     "mistakes errors questions issue issues trouble wonder chance evidence "
     "sign access experience luck use point sense clue better worse bigger "
     "smaller"},
    {BeforeSorry, "i'm im so very really truly feel feels say said deeply"},
    {BeforeI, "know see say said think"},
    {NameSlot, "to from with for in at by about"},
    {NegatedVerb, "give offer promise owe show buy bring get sell serve allow "
                  "leave find see"},
    {ToPlease, "to please"},
    {DoHave, "do don't have"},
    {DoDont, "do don't"},
    {Causative, "send call come check meet take bring give leave put review "
                "make ask write read"},
    {HaveMay, "have may might"},
    {Inverted,
     "can could would should will did does is are was were am has can't "
     "couldn't won't wouldn't isn't aren't wasn't weren't doesn't didn't "
     "hasn't haven't"},
    {WhenWhere, "when where"},
    {Interrogative, "what how why who which whose where"},
    {Article, "a an ever"},
    {Request, "can could would will"},
    {Unproven, "don't may might which whose"},
    {QuestionWord, "what how why who when where"},
    {Opening, "can could would should did does do is are was were has have"},
    {Subject, "you we they he she it the"},
    {Greeting, "hey hi hello sorry"},
    {Negative, "not no never don't didn't isn't can't"},
    {Belief, "think know say said hope believe guess feel sure what everything "
             "all"},
    {Promise, "i'll we'll you'll they'll"},
    {Quantity, "all nothing anything everything anyone none last"},
    {KeyQuestion, "can could does did do would should is are will what how "
                  "when where why who have has"},
    {BeforeOne, "no which other only good big new old last first second third "
                "fourth next right wrong red blue green black white"},
    {AfterOne, "of another day thing"},
    {Waiting, "time times list lists line lines period periods"},
    {PastVerb, "took gave has saw found made left got brought felt"},
    {LetHave, "let have make"},
    {Restart, "think want need have was am"},
    {But, "but"},
    {CueSecond, "actually make i wait no sorry meant mean rather that"},
};
// Words the rules compare one by one. wordNames has the same order.
enum Word : uint8_t {
  wNone, wNo, wActually, wMake, wThat, wI, wMeant, wMean, wSorry, wWait, wOr,
  wRather, wScratch, wOne, wTo, wIt, wShould, wDo, wHave, wWill, wBe, wNot,
  wYou, wPlease, wLet, wBut, wCount
};
constexpr const char *wordNames[wCount] = {
    "",      "no",     "actually", "make",    "that", "i",   "meant",
    "mean",  "sorry",  "wait",     "or",      "rather", "scratch", "one",
    "to",    "it",     "should",   "do",      "have", "will", "be",
    "not",   "you",    "please",   "let",     "but"};
constexpr const char *numberWords = "zero one two three four five six seven "
                                    "eight nine ten eleven twelve";
constexpr const char *tensWords =
    "twenty thirty forty fifty sixty seventy eighty ninety";

// Byte classes. Same results as <cctype> in the C locale, whatever locale the
// host application sets.
enum : uint8_t {
  cUpper = 1,
  cLower = 2,
  cDigit = 4,
  cSymbol = 8,      // marks a token that is copied verbatim
  cNotNumeric = 16, // anything except digits : . and ,
  cCamel = 32,      // capital after a small letter, set during the scan
  cMark = 64,       // . , ? !
  cSpace = 128,
};
constexpr array<uint8_t, 128> makeClasses() {
  array<uint8_t, 128> t{};
  for (int c = 0; c < 128; ++c) {
    uint8_t v = 0;
    if (c >= 'A' && c <= 'Z')
      v |= cUpper;
    if (c >= 'a' && c <= 'z')
      v |= cLower;
    if (c >= '0' && c <= '9')
      v |= cDigit;
    if (c && string_view("/\\@_#=~<>{}[]`$*+|&^%:.,?!").find(char(c)) !=
                 string_view::npos)
      v |= cSymbol;
    if (!(v & cDigit) && c != ':' && c != '.' && c != ',')
      v |= cNotNumeric;
    if (c == '.' || c == ',' || c == '?' || c == '!')
      v |= cMark;
    if (c == ' ' || (c >= 9 && c <= 13))
      v |= cSpace;
    t[c] = v;
  }
  return t;
}
alignas(16) constexpr array<uint8_t, 128> classes = makeClasses();
uint8_t classOf(char c) {
  return (unsigned char)c < 128 ? classes[(unsigned char)c] : cNotNumeric;
}
constexpr bool isMark(char c) {
  return c == '.' || c == ',' || c == '?' || c == '!';
}

enum Flag : uint32_t {
  Glue = 1 << 0,     // punctuation attached to the word before it
  Punct = 1 << 1,    // one of . , ? !
  Comma = 1 << 2,    // the text is ","
  Stop = 1 << 3,     // the text ends a sentence, ignoring closing quotes
  Start = 1 << 4,    // first word of a sentence
  Title = 1 << 5,    // a capital, then no capitals
  Tech = 1 << 6,     // copied verbatim
  Abbrev = 1 << 7,   // keeps its own full stop
  Numeric = 1 << 8,  // number word or digits. Never Tech.
  Cap = 1 << 9,      // a sentence-initial filler was removed before it
  Drop = 1 << 10,
  Capitals = 1 << 11, // has a capital anywhere
  Small = 1 << 12,    // starts with a small letter
  Edited = 1 << 13,   // ends with "ed"
  Dash = 1 << 14,     // starts with "-" and goes on
  Before = 1 << 15,   // Token::before is set
  // From the word table.
  Number = 1 << 16, // zero to twelve
  FunctionWord = 1 << 17,
  Date = 1 << 18, // in Calendar
  Me = 1 << 19,   // the word i
};
// Flags that follow from the set of byte classes in a word alone.
constexpr array<uint16_t, 64> makeWordFlags() {
  array<uint16_t, 64> t{};
  for (int any = 0; any < 64; ++any) {
    const bool digit = any & cDigit, alpha = any & (cUpper | cLower);
    const bool numeric = digit && !(any & cNotNumeric);
    t[size_t(any)] = uint16_t(
        (numeric ? Numeric : 0) |
        ((digit && alpha) || (any & (cCamel | cSymbol)) ? Tech : 0) |
        (any & cUpper ? Capitals : 0));
  }
  return t;
}
constexpr array<uint16_t, 64> wordFlags = makeWordFlags();

struct Token {
  const char *text, *lo; // same length, 16 readable bytes each
  uint64_t is;           // word lists
  uint32_t size, hash;   // hash of lo
  uint32_t flags;
  int32_t id;  // network vocabulary
  int8_t num;  // 0 to 12 for a number word, else -1
  int8_t tens; // 20 to 90 for a tens word, else 0
  Word word;
  char before; // punctuation to insert before it
  bool has(uint32_t f) const { return flags & f; }
  bool in(uint64_t list) const { return is & list; }
  void insert(char mark) {
    before = mark;
    flags |= Before;
  }
};
static_assert(sizeof(Token) == 48);
bool endsSentence(const Token &t) { return (t.flags & (Stop | Abbrev)) == Stop; }
bool same(const Token &a, const Token &b) {
  return a.hash == b.hash && a.size == b.size && !memcmp(a.lo, b.lo, a.size);
}

// Longest cue first. Unused entries are wNone.
struct Cue {
  Word words[4];
  bool strong;
};
constexpr Cue cues[] = {{{wNo, wActually, wMake, wThat}, true},
                        {{wActually, wMake, wThat, wNone}, true},
                        {{wNo, wMake, wThat, wNone}, true},
                        {{wNo, wI, wMeant, wNone}, true},
                        {{wNo, wI, wMean, wNone}, true},
                        {{wSorry, wI, wMeant, wNone}, true},
                        {{wSorry, wI, wMean, wNone}, true},
                        {{wNo, wWait, wNone, wNone}, true},
                        {{wWait, wNo, wNone, wNone}, true},
                        {{wNo, wSorry, wNone, wNone}, true},
                        {{wSorry, wNo, wNone, wNone}, true},
                        {{wNo, wActually, wNone, wNone}, true},
                        {{wActually, wNo, wNone, wNone}, true},
                        {{wOr, wRather, wNone, wNone}, true},
                        {{wScratch, wThat, wNone, wNone}, true},
                        {{wI, wMeant, wNone, wNone}, false},
                        {{wI, wMean, wNone, wNone}, false},
                        {{wMake, wThat, wNone, wNone}, false},
                        {{wSorry, wNone, wNone, wNone}, false},
                        {{wNo, wNone, wNone, wNone}, false}};

// "21" to "99" for joinTens, padded so that 16 bytes are readable.
constexpr auto makeNumbers() {
  array<array<char, 16>, 100> t{};
  for (int j = 0; j < 100; ++j) {
    t[j][0] = char('0' + j / 10);
    t[j][1] = char('0' + j % 10);
  }
  return t;
}
constexpr auto numbers = makeNumbers();
constexpr char questionMark[16] = "?";

// The first 16 bytes of a word with everything after its end cleared.
struct Key {
  uint64_t a, b;
  bool operator==(const Key &) const = default;
};
constexpr array<uint8_t, 32> keyMask = [] {
  array<uint8_t, 32> t{};
  for (size_t j = 0; j < 16; ++j)
    t[j] = 255;
  return t;
}();
Key loadKey(const char *lo, size_t size) {
  Key k, mask;
  memcpy(&k, lo, 16);
  memcpy(&mask, keyMask.data() + 16 - min<size_t>(size, 16), 16);
  return {k.a & mask.a, k.b & mask.b};
}

// One entry per known word of at most 15 bytes. The length sits in the top
// byte of the key, so an empty entry never matches.
struct Entry {
  Key key;
  uint64_t is;
  int32_t id;
  int8_t num, tens;
  Word word;
  uint8_t flags; // Number and later flags, shifted right by 16
};
static_assert(sizeof(Entry) == 32);
constexpr int unknownID = 2;

constexpr int inputs = 222, hidden = 96, middle = 48, outputs = 10;
constexpr int embedding = 16, slots = 12, actions = 11;
constexpr int firstSlot = 10, lastSlot = 11, featureColumn = 192,
              actionColumn = 210;
constexpr size_t networkFloats = actions * 6 + (inputs + 1) * hidden +
                                 (hidden + 1) * middle + (middle + 1) * outputs;

// Decoder history: the last two actions and the last word kept.
struct State {
  int prev[2] = {10, 10}, last = -1;
  void advance(int i, int action) {
    if (action != 1)
      last = i;
    prev[0] = prev[1];
    prev[1] = action;
  }
};
// Four floats. Plain vector arithmetic, so it builds for any processor.
typedef float Four __attribute__((vector_size(16)));
Four four(const float *p) {
  Four v;
  memcpy(&v, p, sizeof v);
  return v;
}
void store(float *p, Four v) { memcpy(p, &v, sizeof v); }
// y[0..48) += the sum of the rows, or of scale[r] * rows[r].
constexpr int block = 48, lanes = block / 4;
void addRows(float *y, const float *const *rows, int count, int from) {
  Four sum[lanes];
  for (int j = 0; j < lanes; ++j)
    sum[j] = four(y + 4 * j);
  for (int r = 0; r < count; ++r)
    for (int j = 0; j < lanes; ++j)
      sum[j] += four(rows[r] + from + 4 * j);
  for (int j = 0; j < lanes; ++j)
    store(y + 4 * j, sum[j]);
}
void addScaled(float *y, const float *columns, int stride, const float *scale,
               int count) {
  Four sum[lanes];
  for (int j = 0; j < lanes; ++j)
    sum[j] = four(y + 4 * j);
  for (int r = 0; r < count; ++r)
    for (int j = 0; j < lanes; ++j)
      sum[j] += scale[r] * four(columns + r * stride + 4 * j);
  for (int j = 0; j < lanes; ++j)
    store(y + 4 * j, sum[j]);
}
// One bit for every positive x. n is a multiple of 16, at most 64.
uint64_t positive(const float *x, int n) {
  uint64_t bits = 0;
#ifdef __aarch64__
  const uint8x16_t weights = {1, 2, 4, 8, 16, 32, 64, 128,
                              1, 2, 4, 8, 16, 32, 64, 128};
  for (int j = 0; j < n; j += 16) {
    const uint16x8_t a = vuzp1q_u16(
        vreinterpretq_u16_u32(vcgtzq_f32(vld1q_f32(x + j))),
        vreinterpretq_u16_u32(vcgtzq_f32(vld1q_f32(x + j + 4))));
    const uint16x8_t b = vuzp1q_u16(
        vreinterpretq_u16_u32(vcgtzq_f32(vld1q_f32(x + j + 8))),
        vreinterpretq_u16_u32(vcgtzq_f32(vld1q_f32(x + j + 12))));
    const uint8x16_t m = vandq_u8(
        vuzp1q_u8(vreinterpretq_u8_u16(a), vreinterpretq_u8_u16(b)), weights);
    bits |= uint64_t(vaddv_u8(vget_low_u8(m)) | vaddv_u8(vget_high_u8(m)) << 8)
            << j;
  }
#else
  for (int j = 0; j < n; ++j)
    bits |= uint64_t(x[j] > 0) << j;
#endif
  return bits;
}
// y += x[k] * column k for every positive x[k].
void addPositive(float *y, const float *columns, const float *x) {
  static_assert(middle == block && hidden == 2 * block);
  Four sum[lanes];
  for (int j = 0; j < lanes; ++j)
    sum[j] = four(y + 4 * j);
  for (int half = 0; half < 2; ++half)
    for (uint64_t bits = positive(x + half * block, block); bits;
         bits &= bits - 1) {
      const int k = half * block + countr_zero(bits);
      const float scale = x[k];
      for (int j = 0; j < lanes; ++j)
        sum[j] += scale * four(columns + k * middle + 4 * j);
    }
  for (int j = 0; j < lanes; ++j)
    store(y + 4 * j, sum[j]);
}
} // namespace

struct fv_student {
  // Weights. params keeps the file layout for the reference arithmetic. The
  // other arrays hold the same numbers by column.
  vector<float> params;
  int size = 0, canID = unknownID, threeID = unknownID, mondayID = unknownID;
  vector<float> first;                     // inputs x hidden
  alignas(64) float second[hidden * middle]; // hidden x middle
  alignas(64) float third[middle * 12] = {}; // middle x outputs, padded to 12
  alignas(64) float actionRow[2][actions][hidden]; // previous actions, by slot
  const float *bias1 = nullptr, *bias2 = nullptr;
  float bias3[12] = {};

  // Known words in a perfect hash: every word has one possible place, so a
  // lookup is one comparison without a loop.
  vector<Entry> table;
  vector<uint16_t> shift; // by the top bits of the hash
  uint64_t multiplier = 0;
  uint32_t tableMask = 0;
  int shiftBits = 0;
  Entry unknown = {};
  unordered_map<string, int> longWords; // over 15 bytes, none at present
  Token marks[32] = {};                 // . , ? ! by their low five bits

  // First-layer rows by (slot, word), filled as they are needed.
  static constexpr uint32_t cacheRows = 1024;
  unique_ptr<float[]> cache; // memory that is never used stays untouched
  vector<uint32_t> cacheTag;

  // Scratch for one call.
  unique_ptr<char[]> scratch; // raw, low, cls and out, one after the other
  size_t room = 0;            // bytes for raw, low and cls each
  char *raw = nullptr, *low = nullptr, *out = nullptr;
  uint8_t *cls = nullptr;
  string big; // a copy of text that is too long to edit
  vector<uint32_t> edges;
  size_t edgeCount = 0;
  bool newline = false;
  vector<Token> tokens;
  Token *t = nullptr;
  int n = 0;
  uint64_t seen = 0, seenTitle = 0;
  bool messy = false; // has a filler or a repeated word
  struct Scores {
    uint32_t call = 0;
    int prev[2], last;
    bool exact;
    float logits[12];
  };
  vector<Scores> memo; // latest scores by position
  uint32_t call = 0;

  bool load(const char *path);
  bool buildTable(const vector<Entry> &words);
  struct Reader;
  bool copyInput(const char *text, size_t len);
  char *run(const char *text, size_t len, bool framed, size_t *outLen);

  bool scan(size_t len);
  void describeLong(Token &w) const;
  bool abbreviation(const Token &w) const;
  bool split();
  void removeDisfluencies();
  void joinTens();
  int findCue(int c, bool &strong, Word &name) const;
  bool ordinaryUse(int l, int r, Word cue) const;
  int repairStart(int l, int r, bool &typed) const;
  bool nameRestart(int s, int l, int r) const;
  int question(int from, int to) const;
  bool certainQuestion(int from, int to) const;
  void addBoundaries();
  void repair();

  int key(int j) const;
  static uint32_t rowTag(int slot, int id);
  static uint32_t rowPlace(uint32_t tag);
  void fillRow(int slot, int id);
  const float *score(int i, const State &state, bool exact);
  void scoreFast(int i, const State &state, float *logits);
  void scoreExact(int i, const State &state, float *logits) const;
  bool numeralAllowed(int j) const;
  int choose(int i, const State &state, bool exact = false);
  double walk(int from, int to, State state, double stopBelow, bool exact);
  bool acceptSpan(int s, int r, int stop, const State &state, double need);
  char *decode(State &state, int &live, int &final, bool &command);
};

namespace {
// ---- Reading ---------------------------------------------------------------

// Fills low, cls and the word edges from raw, which ends in 64 or more spaces.
// Returns false when there are more words than maxTokens.
} // namespace
bool fv_student::scan(size_t len) {
  const char *in = raw;
  char *lower = low;
  uint8_t *kinds = cls;
  uint32_t *edge = edges.data();
  size_t count = 0;
  uint64_t before = 1; // the text starts after a space
  newline = false;
#ifdef __aarch64__
  const uint8x16x4_t t0 = vld1q_u8_x4(classes.data()),
                     t1 = vld1q_u8_x4(classes.data() + 64);
  const uint8x16_t bits = {1, 2, 4, 8, 16, 32, 64, 128,
                           1, 2, 4, 8, 16, 32, 64, 128};
  uint8x16_t previous = vdupq_n_u8(cSpace), breaks = vdupq_n_u8(0);
#else
  uint8_t previous = cSpace;
#endif
  // The byte at len is a space, so the last word always gets its end.
  for (size_t base = 0; base <= len; base += 64) {
    uint64_t spaces;
#ifdef __aarch64__
    uint8x16_t mask[4];
    for (int k = 0; k < 4; ++k) {
      const uint8x16_t c =
          vld1q_u8(reinterpret_cast<const uint8_t *>(in) + base + 16 * k);
      uint8x16_t v = vqtbx4q_u8(vdupq_n_u8(cNotNumeric), t0, c);
      v = vqtbx4q_u8(v, t1, veorq_u8(c, vdupq_n_u8(64)));
      const uint8x16_t capital = vandq_u8(v, vdupq_n_u8(cUpper));
      const uint8x16_t small = vshrq_n_u8(vextq_u8(previous, v, 15), 1);
      previous = v;
      breaks = vorrq_u8(breaks, vorrq_u8(vceqq_u8(c, vdupq_n_u8('\n')),
                                         vceqq_u8(c, vdupq_n_u8('\r'))));
      vst1q_u8(reinterpret_cast<uint8_t *>(lower) + base + 16 * k,
               vorrq_u8(c, vshlq_n_u8(capital, 5)));
      vst1q_u8(kinds + base + 16 * k,
               vorrq_u8(v, vshlq_n_u8(vandq_u8(capital, small), 5)));
      mask[k] = vandq_u8(vcltzq_s8(vreinterpretq_s8_u8(v)), bits);
    }
    const uint8x16_t pairs = vpaddq_u8(vpaddq_u8(mask[0], mask[1]),
                                       vpaddq_u8(mask[2], mask[3]));
    spaces = vgetq_lane_u64(vreinterpretq_u64_u8(vpaddq_u8(pairs, pairs)), 0);
#else
    spaces = 0;
    for (size_t j = base; j < base + 64; ++j) {
      const char c = in[j];
      uint8_t v = classOf(c);
      const bool camel = (v & cUpper) && (previous & cLower);
      previous = v;
      newline |= c == '\n' || c == '\r';
      lower[j] = v & cUpper ? char(c | 32) : c;
      kinds[j] = v | (camel ? cCamel : 0);
      spaces |= uint64_t(v >> 7) << (j - base);
    }
#endif
    // A bit for every change between space and word: start, end, start, end.
    uint64_t turns = spaces ^ (spaces << 1 | before);
    before = spaces >> 63;
    // Always write a multiple of 16, so the loop count is easy to predict.
    const size_t found = size_t(popcount(turns));
    for (size_t j = 0; j < found; j += 16)
      for (size_t k = j; k < j + 16; ++k) {
        edge[count + k] = uint32_t(base) + uint32_t(countr_zero(turns));
        turns &= turns - 1;
      }
    count += found;
    if (count > 2 * maxTokens)
      return false;
  }
#ifdef __aarch64__
  newline = vmaxvq_u8(breaks) != 0;
#endif
  edgeCount = count;
  return true;
}
namespace {
// True when s ends a sentence, ignoring closing quotes and brackets.
bool terminal(const char *s, size_t size) {
  while (size && strchr("\"')]}", s[size - 1]) && s[size - 1])
    --size;
  return size && (s[size - 1] == '.' || s[size - 1] == '?' || s[size - 1] == '!');
}
// True for text that adding a full stop would damage when it is copied.
bool address(const char *s, size_t size) {
  const string_view text(s, size);
  if (text.find_first_of("/\\@_") != string_view::npos)
    return true;
  const size_t dot = text.rfind('.');
  return dot != string_view::npos && dot + 1 < size &&
         (classOf(text[dot + 1]) & (cUpper | cLower));
}
} // namespace
// Everything split() needs, in one local that the compiler can keep in
// registers.
struct fv_student::Reader {
  const char *raw, *low;
  const uint8_t *cls;
  const Entry *table, *unknown;
  const uint16_t *shift;
  uint64_t multiplier;
  uint32_t mask;
  int shiftBits;

  explicit Reader(const fv_student &s)
      : raw(s.raw), low(s.low), cls(s.cls), table(s.table.data()),
        unknown(&s.unknown), shift(s.shift.data()), multiplier(s.multiplier),
        mask(s.tableMask), shiftBits(s.shiftBits) {}
  // The low half finds the entry and identifies the word in comparisons. The
  // top bits choose the shift.
  uint64_t hashOf(Key key, size_t length) const {
    const uint64_t h =
        (key.a ^ rotl(key.b, 29) ^ (uint64_t(length) << 59)) * multiplier;
    return h ^ (h >> 32);
  }
  const Entry &find(Key key, size_t length, uint64_t hash) const {
    key.b |= uint64_t(length) << 56;
    const Entry &e = table[(uint32_t(hash) ^ shift[hash >> shiftBits]) & mask];
    const uint64_t difference = (e.key.a ^ key.a) | (e.key.b ^ key.b);
    return __builtin_unpredictable(difference == 0) ? e : *unknown;
  }
  // Fills w for the word of length bytes at offset at. The caller fixes the
  // hash and id of words that are longer than 15 bytes. Also returns the
  // flags, so that the next word need not wait for them to reach memory.
  __attribute__((always_inline)) uint32_t describe(Token &w, size_t at,
                                                   size_t length) const {
    const char *text = raw + at, *lower = low + at;
    const uint8_t *kinds = cls + at;
    const Key key = loadKey(lower, length),
              kind = loadKey(reinterpret_cast<const char *>(kinds), length);
    const uint64_t hash = hashOf(key, length);
    // For a long word this may find anything, so ignore it below.
    const Entry &e = length < 16 ? find(key, length, hash) : *unknown;
    uint64_t rest = kind.a >> 8 | kind.b;
    if (length > 16) [[unlikely]]
      for (size_t j = 16; j < length; ++j)
        rest |= kinds[j];
    rest |= rest >> 32;
    rest |= rest >> 16;
    rest |= rest >> 8;
    const uint32_t head = kind.a & 255, tail = rest & 255;
    uint16_t ending; // a space stands before every word: this stays in bounds
    memcpy(&ending, lower + length - 2, 2);
    uint32_t flags = wordFlags[(head | tail) & 63] | uint32_t(e.flags) << 16;
    flags |= (flags & Number) >> 8; // Numeric
    flags |= e.is & Big ? Numeric : 0;
    flags |= text[0] == '-' ? Tech | (length > 1 ? Dash : 0) : 0;
    flags &= ~((flags & Numeric) >> 2); // not Tech
    flags |= (head & ~tail & cUpper) * Title | (head >> 1 & 1) * Small;
    flags |= ending == uint16_t('e' | 'd' << 8) ? Edited : 0;
    static_assert(Numeric >> 2 == Tech && Number >> 8 == Numeric &&
                  cUpper == 1 && cLower == 2);
    if (!(kinds[length - 1] & (cUpper | cLower | cDigit))) [[unlikely]]
      flags |= terminal(text, length) ? Stop : 0;
    w = {text,         lower, e.is,  uint32_t(length), uint32_t(hash), flags,
         e.id,         e.num, e.tens, e.word,          0};
    return flags;
  }
};
// The rest of describe for a word that does not fit into a Key.
__attribute__((noinline)) void fv_student::describeLong(Token &w) const {
  for (size_t j = 16; j < w.size; ++j)
    w.hash = w.hash * 31 + uint8_t(w.lo[j]);
  if (!longWords.empty())
    if (auto it = longWords.find(string(w.lo, w.size)); it != longWords.end())
      w.id = it->second;
}
// a.m, e.g, U.S and common titles, without their last full stop.
bool fv_student::abbreviation(const Token &w) const {
  if (w.in(Courtesy))
    return true;
  if (w.size < 3 || w.size % 2 == 0)
    return false;
  for (size_t j = 0; j < w.size; ++j)
    if (j % 2 ? w.text[j] != '.'
              : !(classOf(w.text[j]) & (cUpper | cLower)))
      return false;
  return true;
}
// Only punctuation at the end of a space-delimited chunk is separate, so
// 2.5, example.com, .env and draft_7.mov each stay in one token.
// Returns false when there are more than maxTokens tokens.
bool fv_student::split() {
  const Reader read(*this);
  const uint32_t *edge = edges.data(), *const last = edge + edgeCount;
  Token *const first = t, *w = t, *const full = t + maxTokens;
  uint64_t all = 0, titles = 0;
  uint32_t start = Start; // set when the next word starts a sentence
  uint32_t lastHash = 0;  // of the last token that is not a comma
  bool repeat = false;
  for (; edge < last; edge += 2) {
    const size_t i = edge[0], end = edge[1];
    // Nearly always a word with at most one mark after it. Written without
    // branches, because which one it is cannot be predicted.
    const uint32_t mark = read.cls[end - 1] / cMark & 1;
    size_t word = end - mark;
    if ((word == i) | ((read.cls + word)[-1] & cMark)) [[unlikely]]
      while (word > i && (read.cls[word - 1] & cMark))
        --word;
    if (word > i) [[likely]] {
      if (w >= full)
        return false;
      uint32_t f = read.describe(*w, i, word - i);
      if (word - i > 15) [[unlikely]]
        describeLong(*w);
      if (((read.raw[word] == '.') &
           (w->in(Courtesy) | (read.raw[i + 1] == '.'))) &&
          abbreviation(*w)) [[unlikely]] {
        ++word;
        f = read.describe(*w, i, word - i) | Abbrev;
        if (word - i > 15)
          describeLong(*w);
      }
      w->flags = f | start;
      start = (f & (Stop | Abbrev)) == Stop ? Start : 0;
      all |= w->is;
      titles |= f & Title ? w->is : 0;
      repeat |= w->hash == lastHash;
      lastHash = w->hash;
      ++w;
    }
    if (end - word > 1) [[unlikely]] {
      for (; word + 1 < end; ++word) {
        if (w >= full)
          return false;
        *w = marks[read.raw[word] & 31];
        w->text = read.raw + word;
        w->lo = read.low + word;
        w->flags |= word > i ? Glue : 0;
        ++w;
      }
    }
    // The last mark. Without one this writes a token that does not count.
    const bool counts = word < end;
    if (w >= full && counts)
      return false;
    const Token &m = marks[read.raw[end - 1] & 31];
    *w = m;
    w->text = read.raw + end - 1;
    w->lo = read.low + end - 1;
    w->flags = m.flags | (end - 1 > i ? Glue : 0);
    const uint32_t stop = m.flags & Stop;
    start = counts ? stop * (Start / Stop) : start;
    lastHash = counts && stop ? m.hash : lastHash;
    w += counts;
  }
  n = int(w - first);
  seen = all;
  seenTitle = titles;
  messy = repeat || (all & Filler);
  return true;
}

// ---- Rules -----------------------------------------------------------------

// Remove hesitation sounds and repeated words that English does not double.
// Works in place: the output never gets ahead of the input.
void fv_student::removeDisfluencies() {
  if (!messy)
    return;
  int m = 0;
  bool cap = false;
  for (int j = 0; j < n; ++j) {
    Token &w = t[j]; // later steps only look ahead
    // UM and UH in capitals are kept.
    if (w.in(Filler) &&
        !(w.size == 2 && w.text[0] == 'U' && (classOf(w.text[1]) & cUpper))) {
      const bool start = m == 0 || endsSentence(t[m - 1]);
      cap |= start;
      const bool comma = j + 1 < n && t[j + 1].has(Comma);
      const bool stop =
          j + 1 < n && (t[j + 1].flags & (Punct | Stop)) == (Punct | Stop);
      if (m && t[m - 1].has(Comma) && (comma || stop || j + 1 == n))
        --m;
      if (comma || (stop && start))
        ++j;
      continue;
    }
    if (!w.has(Punct | Tech) && m) {
      const bool comma = t[m - 1].has(Comma) && m > 1;
      const Token &last = t[m - 1 - comma];
      if (same(last, w) &&
          !(last.has(Title) && w.has(Title) && w.word != wI)) {
        const uint64_t before = m > 1 + comma ? t[m - 2 - comma].is : 0;
        const Token *next = j + 1 < n ? &t[j + 1] : nullptr;
        bool repeat =
            w.in(Stutter) && !(w.in(WasWere) &&
                               (before & (Pronoun | Conjunction | Determiner)));
        // Auxiliary restarts before a participle or adverb. Preserve genuine
        // repetitions like "had had" and relative clauses ending in "has".
        if (!comma && w.in(HasHave) && next && !(before & WhoThatOne) &&
            (next->has(Edited) || next->in(Participle)))
          repeat = true;
        // "Send send the file": the recognizer kept the capital of the restart.
        const bool opening = m == 1 || (!comma && endsSentence(t[m - 2]));
        if (!comma && opening && last.has(Title) && !w.has(Title) && next &&
            !w.in(Emphatic) && !w.has(Numeric) &&
            next->in(Determiner | Object))
          repeat = true;
        if (repeat) {
          m -= comma;
          continue;
        }
      }
    }
    if (!w.has(Punct)) {
      if (cap)
        w.flags |= Cap;
      cap = false;
      w.flags &= ~Start;
      if (m == 0 || endsSentence(t[m - 1]))
        w.flags |= Start;
    }
    if (m != j)
      t[m] = w;
    ++m;
  }
  n = m;
}
// Merge a cardinal tens word and its unit before building the feature window.
void fv_student::joinTens() {
  for (int j = 1; j < n; ++j) {
    if (t[j].num < 1 || t[j].num > 9 || !t[j - 1].tens)
      continue;
    const char *text = numbers[t[j - 1].tens + t[j].num].data();
    const Key key = loadKey(text, 2);
    Token w = {};
    w.text = w.lo = text;
    w.size = 2;
    const Reader read(*this);
    const uint64_t hash = read.hashOf(key, 2);
    w.hash = uint32_t(hash);
    w.id = read.find(key, 2, hash).id;
    w.num = -1;
    w.flags = Numeric | (t[j - 1].flags & Start);
    t[j - 1] = w;
    memmove(t + j, t + j + 1, size_t(n - j - 1) * sizeof(Token));
    --n;
  }
}

// Returns the end of the longest cue starting at c, or c if there is none.
int fv_student::findCue(int c, bool &strong, Word &name) const {
  if (c >= n || !t[c].in(CueStart))
    return c;
  // Only "no" and "sorry" are cues by themselves. Most tokens stop here.
  if (t[c].word != wNo && t[c].word != wSorry) {
    const int next = c + 1 < n && t[c + 1].has(Comma) ? c + 2 : c + 1;
    if (next >= n || !t[next].in(CueSecond))
      return c;
  }
  for (const Cue &cue : cues) {
    int j = c;
    bool ok = true;
    for (int k = 0; k < 4 && cue.words[k] != wNone && ok; ++k) {
      if (k && j < n && t[j].has(Comma))
        ++j;
      ok = j < n && t[j].word == cue.words[k];
      j += ok;
    }
    if (ok) {
      strong = cue.strong;
      name = cue.words[0];
      return j;
    }
  }
  return c;
}
// Negation, apology and ordinary uses of a weak cue word.
bool fv_student::ordinaryUse(int l, int r, Word cue) const {
  const Token &before = t[l], &after = t[r];
  // "Give Ana no English books" negates an object. A capitalized
  // adjective is not sufficient evidence that the recipient changed.
  if (cue == wNo && l > 0 && before.has(Title) && after.has(Title) &&
      r + 1 < n && !t[r + 1].has(Punct) && !t[r + 1].in(Function) &&
      t[l - 1].in(Giving))
    return true;
  // "We left at seven no one was there"
  if (cue == wNo && after.word == wOne && r + 1 < n &&
      (t[r + 1].in(Auxiliary) || t[r + 1].has(Edited)))
    return true;
  if (before.has(Numeric) && after.has(Numeric))
    return false;
  if (before.in(Function) && !before.in(Object))
    return true;
  if (cue == wNo)
    return before.in(BeforeNo) || after.in(AfterNo | Conjunction);
  if (cue == wSorry)
    return before.in(BeforeSorry) || after.in(Preposition | Conjunction);
  if (cue == wI)
    return before.in(BeforeI) || after.word == wTo || after.in(Conjunction);
  return false;
}
// First token of the text being replaced, or -1 when the sides do not match.
int fv_student::repairStart(int l, int r, bool &typed) const {
  typed = true;
  auto name = [&](int j) {
    return t[j].has(Title) && !t[j].has(Drop | Numeric) && !t[j].in(Function);
  };
  auto run = [&](int j, int step) {
    int count = 0;
    while (j >= 0 && j < n && (t[j].flags & (Numeric | Drop)) == Numeric) {
      ++count;
      j += step;
    }
    return count;
  };
  if (t[r].has(Numeric)) {
    const int right = run(r, 1);
    int end = l;
    // "5 pm no 6 pm": both sides carry the same unit.
    if (!t[l].has(Numeric) && l > 0 && r + right < n && same(t[l], t[r + right]))
      --end;
    const int left = run(end, -1);
    return left && left == right ? end - left + 1 : -1;
  }
  if (t[r].in(Calendar) || t[l].in(Calendar))
    return t[r].in(Calendar) && t[l].in(Calendar) ? l : -1;
  if (t[r].has(Tech) || t[l].has(Tech))
    return t[r].has(Tech) && t[l].has(Tech) ? l : -1;
  // Restart from a repeated function word: "to Alex, no, to Lee".
  if (t[r].in(Function)) {
    if (t[r].in(Pronoun))
      return -1;
    for (int j = l - 1; j >= max(0, l - maxRetrace); --j) {
      if (t[j].has(Drop) || endsSentence(t[j]))
        break;
      if (same(t[j], t[r]))
        return j;
    }
    return -1;
  }
  if (name(r) || name(l)) {
    if (!name(r) || !name(l))
      return -1;
    int right = 1, s = l;
    while (r + right < n && name(r + right))
      ++right;
    // A capital that opens the sentence may be a verb: "Call Samir no Rhea".
    while (s > 0 && name(s - 1) && !t[s - 1].in(Calendar) &&
           (!t[s - 1].has(Start) || l - s + 2 <= right))
      --s;
    return s;
  }
  // Common noun phrase. A following object or determiner means r is a verb.
  typed = false;
  if (t[l].in(Function) || t[l].has(Numeric) ||
      (r + 1 < n && (name(r + 1) || t[r + 1].in(Determiner | Object))))
    return -1;
  int s = l;
  auto content = [&](int j) {
    return !t[j].has(Drop | Punct | Numeric | Tech | Title) &&
           !t[j].in(Function);
  };
  if (!content(l))
    return -1;
  while (s > 0 && l - s + 1 < maxPhrase && content(s - 1))
    --s;
  // Without a clear left edge, replace one word and keep the verb before it.
  const bool edge =
      s > 0 && !t[s - 1].has(Drop) &&
      (t[s - 1].in(Determiner | Preposition) || t[s - 1].has(Numeric));
  return edge ? s : l;
}

// "to Rome no Berlin", "Remind Asha no Zain about": two names of equal length
// fill one slot. Verbs that take a negated object are left to the network.
bool fv_student::nameRestart(int s, int l, int r) const {
  const int next = r + l - s + 1;
  auto name = [&](int j) {
    return (t[j].flags & (Title | Numeric | Tech)) == Title &&
           !t[j].in(Function);
  };
  if (s < 1 || next > n || t[s - 1].has(Drop))
    return false;
  for (int j = 0; j <= l - s; ++j)
    if (!name(s + j) || !name(r + j))
      return false;
  const bool closed = next == n || t[next].has(Punct);
  if (!closed && !t[next].in(Preposition | Conjunction | Determiner))
    return false;
  const Token &before = t[s - 1];
  if (before.in(NameSlot))
    return true;
  return !closed && !before.in(Function) && !before.has(Punct) &&
         !before.in(NegatedVerb) &&
         (before.has(Start) || (s > 1 && t[s - 2].in(ToPlease | Modal)));
}

// 1 question, 0 statement, -1 when the network should decide.
int fv_student::question(int from, int to) const {
  int v[3], words = 0; // only the first three words matter
  for (int j = from; j < to && words < 3; ++j)
    if (!t[j].has(Drop | Punct))
      v[words++] = j;
  if (words < 2)
    return -1;
  const Token &a = t[v[0]], &b = t[v[1]];
  const bool name = b.has(Title) && !b.in(Function);
  const bool subject = b.in(Pronoun | Determiner) || name;
  // "Do it now" and "Have it ready" are commands, never questions.
  if (a.in(DoHave) && b.word == wIt)
    return 0;
  // "Should you need help, call me" is a condition.
  if (a.word == wShould && subject)
    for (int j = v[1] + 1; j + 1 < to; ++j)
      if ((t[j].flags & (Drop | Comma)) == Comma && !t[j + 1].in(Conjunction))
        return 0;
  if (a.in(DoDont))
    return b.in(Pronoun)              ? 1
           : name || b.in(Determiner) ? -(a.word == wDo)
                                      : 0;
  // Causative imperative: "Have Sam call me", unlike "Have they called?"
  if (a.word == wHave && words > 2 && (name || b.in(Object)) &&
      t[v[2]].in(Causative))
    return 0;
  if (a.in(HaveMay))
    return b.in(Pronoun) ? 1 : a.word == wHave ? -1 : 0;
  if (a.word == wWill && name && words > 2) {
    const Token &c = t[v[2]];
    if (c.in(Auxiliary) && c.word != wBe && c.word != wHave)
      return 0;
    // "Will called", but not "Will Asha need"
    return c.size > 3 && c.has(Edited) && c.lo[c.size - 3] != 'e' ? 0 : 1;
  }
  if (a.in(Inverted))
    return b.word == wNot ? 0 : subject ? 1 : -1;
  if (a.in(WhenWhere) && b.in(Auxiliary))
    return 1;
  if (a.in(Interrogative))
    return b.in(Pronoun | Article) ? 0 : b.word == wTo ? -1 : 1;
  // "After lunch, could you call?" has its question in the main clause.
  if (!(seen & Request))
    return 0;
  const bool opener = a.in(Subordinator);
  bool comma = false, afterComma = false;
  for (int j = from; j + 1 < to; ++j) {
    if (t[j].has(Drop))
      continue;
    afterComma = comma;
    comma = t[j].has(Comma);
    if (j > from && t[j].in(Request) && t[j + 1].word == wYou &&
        (afterComma || t[j].before == ',' ||
         (opener && !t[j - 1].in(Function))))
      return 1;
  }
  return 0;
}
// True when inverted word order alone proves a question. This is stricter than
// question() because it overrides a full stop that is already in the input.
bool fv_student::certainQuestion(int from, int to) const {
  int v[3], words = 0;
  for (int j = from; j < to && words < 3; ++j)
    if (!t[j].has(Drop | Punct))
      v[words++] = j;
  if (words < 3 || question(from, to) != 1)
    return false;
  if (t[v[0]].in(Unproven))
    return false;
  if (!t[v[0]].in(QuestionWord))
    return true;
  const Token &c = t[v[2]];
  return t[v[1]].in(Auxiliary) && (c.in(Pronoun | Determiner) ||
                                   (c.has(Title) && !c.in(Function)));
}
// Add boundaries only where the wording gives clear evidence for them.
void fv_student::addBoundaries() {
  auto previous = [&](int j) {
    do
      --j;
    while (j >= 0 && t[j].has(Drop));
    return j;
  };
  if (seenTitle & Opening)
    for (int j = 1, from = 0; j + 1 < n; ++j) {
      if (t[j].has(Drop))
        continue;
      if (t[j].has(Start)) {
        from = j;
        continue;
      }
      if (!t[j].has(Title) || !t[j].in(Opening))
        continue;
      const Token &next = t[j + 1];
      const int p = previous(j);
      if (p > from && !t[p].has(Punct) &&
          ((next.in(Subject) && !next.has(Capitals)) ||
           (next.word == wI && next.has(Capitals))) &&
          !t[p].in(Function)) {
        t[j].insert(question(from, j) == 1 ? '?' : '.');
        t[j].flags |= Start;
        from = j;
      }
    }
  for (int from = 0; from < n;) {
    int to = from + 1, mark = n; // mark: first punctuation still in the text
    uint64_t words = 0;
    if ((t[from].flags & (Drop | Punct)) == Punct)
      mark = from;
    for (; to < n && !t[to].has(Start); ++to) {
      words |= t[to].is;
      if ((t[to].flags & (Drop | Punct)) == Punct && mark == n)
        mark = to;
    }
    // A final stop says nothing about missing commas inside the sentence.
    int body = to;
    while (body > from + 1 &&
           (t[body - 1].flags & (Punct | Stop)) == (Punct | Stop))
      --body;
    if (to - body == 1 && !t[body].has(Drop) && t[body].text[0] == '.' &&
        certainQuestion(from, body))
      t[body].text = questionMark; // id keeps the original network key
    if (mark >= body && !t[from].has(Drop)) {
      const Token &a = t[from];
      if (a.in(Greeting) && from + 2 < to && t[from + 1].has(Title) &&
          !t[from + 1].in(Function) && !t[from + 2].has(Drop) &&
          (t[from + 2].in(Pronoun | Auxiliary) || t[from + 2].word == wPlease))
        t[from + 2].insert(',');
      const bool opener = a.in(Subordinator) && from + 1 < to &&
                          !t[from + 1].in(Auxiliary);
      int onset = -1, weak = -1;
      bool negative = false;
      if (opener || (words & But))
        for (int j = from + 1; j + 1 < to; ++j) {
          if (t[j].has(Drop))
            continue;
          const Token &w = t[j], &next = t[j + 1];
          const int p = previous(j);
          negative |= w.in(Negative);
          if (p < from)
            continue;
          const Token &q = t[p];
          if (opener && j > from + 1 && !q.in(Function)) {
            if (onset < 0 && (w.word == wPlease ||
                              (w.word == wLet && next.in(Object)) ||
                              (w.in(Request) && next.word == wYou)))
              onset = j;
            if (weak < 0 && !q.in(Belief) &&
                (w.in(Promise) || (w.in(Pronoun) && next.in(Modal))))
              weak = j;
          }
          if (w.word == wBut && !negative && j - from >= 4 &&
              next.in(Pronoun | Determiner) && !q.in(Quantity))
            t[j].insert(',');
        }
      if (onset < 0)
        onset = weak;
      if (onset >= 0)
        t[onset].insert(',');
    }
    from = to;
  }
}

// ---- Network ---------------------------------------------------------------

// Same input keys as train.py.
int fv_student::key(int j) const {
  const Token &w = t[j];
  if (j == 0)
    return w.in(KeyQuestion) ? canID : w.id;
  if (w.num >= 0)
    return threeID;
  return w.has(Title) && w.word != wI ? mondayID : w.id;
}
// Where the cache keeps what word id adds to the first layer from one slot.
uint32_t fv_student::rowTag(int slot, int id) {
  return uint32_t(id) * slots + uint32_t(slot) + 1;
}
uint32_t fv_student::rowPlace(uint32_t tag) {
  static_assert(cacheRows == 1u << (32 - 22));
  return (tag * 0x9E3779B1u) >> 22;
}
void fv_student::fillRow(int slot, int id) {
  const uint32_t tag = rowTag(slot, id), at = rowPlace(tag);
  float *out = cache.get() + at * hidden;
  const float *columns = first.data() + slot * embedding * hidden;
  const float *scale = params.data() + id * embedding;
  memset(out, 0, hidden * sizeof(float));
  addScaled(out, columns, hidden, scale, embedding);
  addScaled(out + block, columns + block, hidden, scale, embedding);
  cacheTag[at] = tag;
}
void fv_student::scoreFast(int i, const State &state, float *logits) {
  const float *rows[slots + 18 + 2];
  int count = 0;
  alignas(16) float h[hidden], g[middle];
  memcpy(h, bias1, sizeof h);
  auto flush = [&] {
    addRows(h, rows, count, 0);
    addRows(h + block, rows, count, block);
    count = 0;
  };
  auto embed = [&](int slot, int j) {
    const int id = j < 0 ? 0 : j >= n ? 1 : key(j);
    const uint32_t tag = rowTag(slot, id), at = rowPlace(tag);
    if (cacheTag[at] != tag) [[unlikely]] {
      flush(); // the new row may replace one that is still waiting
      fillRow(slot, id);
    }
    rows[count++] = cache.get() + at * hidden;
  };
  for (int slot = 0; slot < 10; ++slot)
    embed(slot, i - 4 + slot);
  embed(firstSlot, 0);
  embed(lastSlot, state.last);
  for (int k = 0; k < 6; ++k) {
    const int j = i - 2 + k;
    if (j < 0 || j >= n)
      continue;
    const float *column = first.data() + (featureColumn + 3 * k) * hidden;
    if (t[j].has(Title))
      rows[count++] = column;
    if (t[j].num >= 0)
      rows[count++] = column + hidden;
    if (j + 1 < n && same(t[j], t[j + 1]))
      rows[count++] = column + 2 * hidden;
  }
  rows[count++] = actionRow[0][state.prev[0]];
  rows[count++] = actionRow[1][state.prev[1]];
  flush();
  memcpy(g, bias2, sizeof g);
  addPositive(g, second, h);
  // Four sums side by side, because one would wait for itself.
  Four sum[4][3] = {{four(bias3), four(bias3 + 4), four(bias3 + 8)}};
  for (int k = 0; k < middle; k += 4)
    for (int side = 0; side < 4; ++side) {
      const float scale = max(0.f, g[k + side]);
      for (int j = 0; j < 3; ++j)
        sum[side][j] += scale * four(third + (k + side) * 12 + 4 * j);
    }
  for (int j = 0; j < 3; ++j)
    store(logits + 4 * j, (sum[0][j] + sum[1][j]) + (sum[2][j] + sum[3][j]));
}
namespace {
const float *layer(const float *p, const float *x, int n, float *out, int m,
                   bool relu = true) {
  cblas_sgemv(CblasRowMajor, CblasNoTrans, m, n, 1, p, n, x, 1, 0, out, 1);
  p += n * m;
  for (int j = 0; j < m; ++j) {
    out[j] += p[j];
    if (relu)
      out[j] = max(0.f, out[j]);
  }
  return p + m;
}
} // namespace
// The reference arithmetic. Settles near ties.
void fv_student::scoreExact(int i, const State &state, float *logits) const {
  float input[inputs], h[hidden], g[middle];
  float *x = input;
  auto embed = [&](int j) {
    const int id = j < 0 ? 0 : j >= n ? 1 : key(j);
    x = copy_n(params.data() + id * embedding, embedding, x);
  };
  for (int j = i - 4; j < i + 6; ++j)
    embed(j);
  embed(0);
  embed(state.last);
  for (int j = i - 2; j < i + 4; ++j) {
    const bool ok = j >= 0 && j < n;
    *x++ = ok && t[j].has(Title);
    *x++ = ok && t[j].num >= 0;
    *x++ = ok && j + 1 < n && same(t[j], t[j + 1]);
  }
  const float *p = params.data() + size_t(size) * embedding;
  for (int k = 0; k < 2; ++k)
    x = copy_n(p + state.prev[k] * 6, 6, x);
  p = layer(p + actions * 6, input, inputs, h, hidden);
  p = layer(p, h, hidden, g, middle);
  layer(p, g, middle, logits, outputs, false);
}
// Scores for position i. They depend only on i and state, so the last ones for
// each position are kept: decoding asks again for what a repair has scored.
const float *fv_student::score(int i, const State &state, bool exact) {
  Scores &m = memo[size_t(i)];
  if (m.call != call || m.last != state.last || m.prev[0] != state.prev[0] ||
      m.prev[1] != state.prev[1] || (exact && !m.exact)) {
    if (exact)
      scoreExact(i, state, m.logits);
    else
      scoreFast(i, state, m.logits);
    m.call = call;
    m.last = state.last;
    m.prev[0] = state.prev[0];
    m.prev[1] = state.prev[1];
    m.exact = exact;
  }
  return m.logits;
}
bool fv_student::numeralAllowed(int j) const {
  if (t[j].num != 1)
    return t[j].num >= 0;
  // "one" is often a pronoun: no one, the one, one of them.
  int p = j - 1;
  while (p >= 0 && t[p].has(Drop))
    --p;
  return !(p >= 0 && t[p].in(Determiner | BeforeOne)) &&
         !(j + 1 < n && t[j + 1].in(AfterOne));
}
// Action for token i: 0 copy, 1 drop, 2 capitalize, 3 lowercase, 4 numeral.
// The network runs only when its scores can change the action.
int fv_student::choose(int i, const State &state, bool exact) {
  const Token &w = t[i];
  if (w.has(Drop))
    return 1;
  if (w.has(Punct | Tech))
    return 0;
  const bool allowed[] = {
      true, false,
      w.has(Small) && w.has(Start | Me | Date),
      (w.flags & (Title | Start | Me | FunctionWord)) == (Title | FunctionWord),
      numeralAllowed(i)};
  if (!allowed[2] && !allowed[3] && !allowed[4])
    return 0;
  for (;;) {
    const float *logits = score(i, state, exact);
    int action = 0;
    for (int a = 2; a < 5; ++a)
      if (allowed[a] && logits[a] > logits[action])
        action = a;
    if (exact)
      return action;
    for (int a = 0; a < 5; ++a)
      exact |= allowed[a] && a != action && logits[action] - logits[a] < nearTie;
    if (!exact)
      return action;
  }
}
// Log probability of the current keep or drop choices in [from, to). Every
// step can only lower it, so it stops once it is below stopBelow.
double fv_student::walk(int from, int to, State state, double stopBelow,
                        bool exact) {
  double total = 0;
  for (int i = from; i < to && total >= stopBelow; ++i) {
    const float *logits = score(i, state, exact);
    const double top = *max_element(logits, logits + 5);
    double keep = 0;
    for (int a : {0, 2, 3, 4})
      keep += exp(logits[a] - top);
    const double drop = exp(logits[1] - top);
    total += log(max(1e-12, t[i].has(Drop) ? drop : keep) / (keep + drop));
    state.advance(i, choose(i, state, exact));
  }
  return total;
}
// Whether removing [s, r) scores more than need above keeping it.
bool fv_student::acceptSpan(int s, int r, int stop, const State &state,
                            double need) {
  bool dropped[maxTokens];
  for (int j = s; j < r; ++j)
    dropped[j] = t[j].has(Drop);
  auto mark = [&](bool drop) {
    for (int j = s; j < r; ++j)
      if (drop || dropped[j])
        t[j].flags |= Drop;
      else
        t[j].flags &= ~Drop;
  };
  constexpr double never = -INFINITY;
  // Both totals are at most 0, so the likelier side often decides alone.
  const float *logits = score(s, state, false);
  const bool dropFirst =
      logits[1] > max({logits[0], logits[2], logits[3], logits[4]});
  double drop, keep, margin;
  if (dropFirst) {
    mark(true);
    drop = walk(s, stop, state, never, false);
    if (drop > need + nearRepair)
      return true;
    mark(false);
    keep = walk(s, stop, state, drop - need - nearRepair, false);
  } else {
    keep = walk(s, stop, state, never, false);
    mark(true);
    drop = walk(s, stop, state, keep + need - nearRepair, false);
  }
  margin = drop - keep;
  if (fabs(margin - need) <= nearRepair) {
    mark(true);
    drop = walk(s, stop, state, never, true);
    mark(false);
    keep = walk(s, stop, state, never, true);
    margin = drop - keep;
  }
  mark(false);
  return margin > need;
}
// Structure proposes one complete span. The network scores keeping it
// against removing it, using the context the model was trained on.
void fv_student::repair() {
  State shared; // decoder state after the first ready tokens
  int ready = 0;
  for (int c = 1; c < n; ++c) {
    if (!t[c].in(CueStart) || t[c].has(Start))
      continue;
    bool strong = false, typed = false;
    Word cue = wNone;
    int end = findCue(c, strong, cue);
    if (end == c)
      continue;
    // Join stacked cues: "no sorry I meant".
    for (;;) {
      const int next = end < n && t[end].has(Comma) ? end + 1 : end;
      bool ignored;
      Word word;
      const int more = findCue(next, ignored, word);
      if (more == next)
        break;
      end = more;
      strong = true;
    }
    int l = c - 1, r = end;
    if (t[l].has(Comma))
      --l;
    if (r < n && t[r].has(Comma))
      ++r;
    if (l < 0 || r >= n || t[l].has(Punct | Drop) || t[r].has(Punct) ||
        (!strong && ordinaryUse(l, r, cue))) {
      c = end - 1;
      continue;
    }
    int s = repairStart(l, r, typed);
    // Explicit retrace with a repeated verb, e.g. "bring X scratch that bring
    // Y".
    if (cue == wScratch && !t[r].has(Tech)) {
      for (int j = l - 1; j >= max(0, l - maxRetrace); --j) {
        if (endsSentence(t[j]))
          break;
        if (same(t[j], t[r])) {
          s = j;
          typed = true;
          break;
        }
      }
    }
    // Bare "no" often negates a verb ("found no evidence"). Require a
    // bounded noun phrase on the left before treating it as a restart.
    const bool unbounded = s <= 0 || !(t[s - 1].in(Determiner | Preposition) ||
                                       t[s - 1].has(Numeric));
    const bool likelyVerb = t[l].has(Edited) || t[l].in(PastVerb);
    // "promised no wait times": wait belongs to the negated noun.
    const bool negatedWait = cue == wNo && r == end &&
                             t[end - 1].word == wWait && t[r].in(Waiting);
    if (s < 0 || negatedWait || (cue == wMake && !typed) ||
        (cue == wNo && strong && !typed && unbounded && likelyVerb) ||
        (cue == wNo && !strong && !typed && (unbounded || likelyVerb))) {
      c = end - 1;
      continue;
    }
    const double prior =
        (typed ? typedPrior : phrasePrior) + (strong ? strongPrior : 0);
    const bool numericRestart = t[l].has(Numeric) && t[r].has(Numeric) &&
                                (strong || cue == wNo || cue == wSorry) &&
                                t[r].word != wOne;
    const bool retrace =
        same(t[s], t[r]) &&
        (cue == wScratch || (typed && t[r].in(Determiner) && cue == wNo));
    // A causative verb expects one recipient before the infinitive.
    const bool recipient = cue == wNo && typed && s > 0 && t[l].has(Title) &&
                           t[r].has(Title) && t[s - 1].in(LetHave) &&
                           r + 1 < n && !t[r + 1].has(Punct) &&
                           !t[r + 1].in(Function);
    // The network's say is limited, so it cannot outweigh a larger prior.
    bool accept = recipient || retrace || numericRestart ||
                  ((cue == wNo || cue == wSorry) && typed &&
                   nameRestart(s, l, r)) ||
                  prior > neuralLimit;
    if (!accept && prior > -neuralLimit) {
      // Both versions share every token before s.
      if (s < ready) {
        shared = State();
        ready = 0;
      }
      for (; ready < s; ++ready)
        shared.advance(ready, choose(ready, shared));
      accept = acceptSpan(s, r, min(n, r + 2), shared, -prior);
    }
    if (accept) {
      for (int j = s; j < r; ++j)
        t[j].flags |= Drop;
      if (s < ready) { // the shared state saw tokens that are now dropped
        shared = State();
        ready = 0;
      }
      c = r - 1;
    } else {
      c = end - 1;
    }
  }
}

// ---- Writing ---------------------------------------------------------------

// Writes the edited text to out and leaves state at the end of the input.
// Returns the end of the text, or null if it would not fit. The text starts
// with a space unless its first token was attached to a word that is gone.
char *fv_student::decode(State &state, int &live, int &final, bool &command) {
  char *const begin = out, *const limit = out + room + 2 * maxTokens;
  char *o = out;
  const Token *const all = t;
  const int count = n;
  State now = state;
  uint32_t kept = 0;
  int words = 0, last = -1;
  bool cap = false;
  for (int i = 0; i < count; ++i) {
    const Token &w = all[i];
    const uint32_t f = w.flags;
    const size_t size = w.size;
    if (size_t(limit - o) < size + 24) [[unlikely]]
      return nullptr;
    // Whether anything but a plain copy is possible.
    const uint32_t open = f & Small ? f & (Start | Me | Date) : 0;
    const bool close = (f & (Title | Start | Me | FunctionWord)) ==
                       (Title | FunctionWord);
    int action = 0;
    if ((f & (Drop | Cap | Before | Number)) | open | uint32_t(close) |
        uint32_t(cap)) [[unlikely]] {
      action = choose(i, now);
      if (f & Drop) {
        cap |= (f & (Start | Title)) == (Start | Title);
        now.advance(i, action);
        continue;
      }
      if ((f & Before) && o != begin && !isMark(o[-1]))
        *o++ = w.before;
      *o = ' ';
      o += !(f & Glue);
      char *const head = o;
      if (action == 4) {
        if (w.num > 9)
          *o++ = '1';
        *o++ = char('0' + w.num % 10);
      } else {
        memcpy(o, action == 3 ? w.lo : w.text, size);
        o += size;
      }
      if (!(f & Punct)) {
        if (!(f & Tech) && (action == 2 || cap || (f & Cap)) &&
            (classOf(*head) & cLower))
          *head = char(*head - 32);
        cap = false;
      }
    } else {
      *o = ' ';
      o += !(f & Glue);
      if (size <= 16) [[likely]]
        memcpy(o, w.text, 16); // both sides have the room
      else
        memcpy(o, w.text, size);
      o += size;
    }
    ++words;
    last = i;
    kept |= f;
    now.advance(i, action);
  }
  state = now;
  live = words;
  final = last;
  command = kept & Dash;
  return o;
}
// Puts the text in raw, followed by spaces, with room in the other buffers.
// The text may be our own previous result.
bool fv_student::copyInput(const char *text, size_t len) {
  constexpr size_t front = 16, tail = 128;
  if (len + tail > room) {
    const size_t want = max<size_t>(len + tail, max<size_t>(4096, room * 2));
    unique_ptr<char[]> fresh(new (nothrow)
                                 char[4 * (want + front) + 2 * maxTokens]);
    if (!fresh)
      return false;
    raw = fresh.get() + front;
    low = raw + want + front;
    cls = reinterpret_cast<uint8_t *>(low + want + front);
    out = low + 2 * (want + front);
    if (len)
      memcpy(raw, text, len);
    room = want;
    scratch = std::move(fresh);
    raw[-1] = low[-1] = ' ';
    cls[-1] = cSpace;
  } else if (len) {
    memmove(raw, text, len);
  }
  memset(raw + len, ' ', tail);
  return true;
}
// Every result has room for one more byte.
char *fv_student::run(const char *text, size_t len, bool framed,
                      size_t *outLen) {
  *outLen = len;
  if ((framed && len > maxText) || len > UINT32_MAX / 8) {
    string copy(text, len); // text may point into big
    big = std::move(copy);
    return big.data();
  }
  if (!copyInput(text, len))
    return nullptr;
  if (!scan(len) || (framed && newline) || edgeCount == 0 || !split())
    return raw;
  if (++call == 0) { // four billion calls: forget the old scores
    fill(memo.begin(), memo.end(), Scores());
    call = 1;
  }
  removeDisfluencies();
  if (n == 0)
    return raw;
  if (seen & Big)
    joinTens();
  // Remove an immediate restart of a first-person clause, preserving
  // deliberate single-word emphasis and any marked sentence boundary.
  if (n > 4 && t[0].word == wI && t[2].word == wI && t[1].in(Restart) &&
      same(t[1], t[3])) {
    memmove(t + 2, t + 4, size_t(n - 4) * sizeof(Token));
    n -= 2;
  }
  if (seen & CueStart)
    repair();
  addBoundaries();
  State state;
  int live = 0, final = -1;
  bool command = false;
  char *end = decode(state, live, final, command);
  if (!end || end == out)
    return raw;
  char *const begin = out + (*out == ' ');
  *outLen = size_t(end - begin);
  const Token &w = t[final];
  if (w.has(Punct | Stop) || command || (w.has(Tech) && address(w.text, w.size)))
    return begin;
  int from = n - 1; // the last sentence
  while (from > 0 && !t[from].has(Start))
    --from;
  const int kind = question(from, n);
  bool ask = kind == 1;
  if (live < 3 || kind < 0) {
    const float *f = score(n, state, false);
    if (fabsf(f[9] - max(f[5], f[7])) < nearTie || fabsf(f[7] - f[5]) < nearTie)
      f = score(n, state, true);
    if (live < 3 && f[9] >= max(f[5], f[7]))
      return begin;
    ask |= kind < 0 && f[7] > f[5];
  }
  *end = ask ? '?' : '.'; // decode left room for it
  ++*outLen;
  return begin;
}

// ---- Loading ---------------------------------------------------------------

// Finds a multiplier and shifts that give every word its own entry.
bool fv_student::buildTable(const vector<Entry> &words) {
  unknown.id = unknownID;
  unknown.num = -1;
  size_t entries = bit_ceil(max<size_t>(words.size() * 3 / 2, 64));
  for (int attempt = 0; attempt < 64; ++attempt) {
    if (attempt % 16 == 15)
      entries *= 2;
    const size_t groups = entries / 2;
    multiplier = 0x9E3779B97F4A7C15ull + 0xD1B54A32D192ED02ull * uint64_t(attempt);
    tableMask = uint32_t(entries - 1);
    shiftBits = 64 - countr_zero(groups);
    table.assign(entries, unknown);
    shift.assign(groups, 0);
    vector<vector<pair<uint32_t, const Entry *>>> group(groups);
    for (const Entry &e : words) {
      const size_t length = e.key.b >> 56;
      const uint64_t h =
          Reader(*this).hashOf({e.key.a, e.key.b << 8 >> 8}, length);
      group[h >> shiftBits].push_back({uint32_t(h), &e});
    }
    vector<uint32_t> order(groups);
    for (size_t j = 0; j < groups; ++j)
      order[j] = uint32_t(j);
    stable_sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) {
      return group[a].size() > group[b].size();
    });
    bool placed = true;
    for (uint32_t g : order) {
      placed = group[g].empty();
      for (size_t s = 0; s < min<size_t>(entries, 65536) && !placed; ++s) {
        size_t done = 0;
        for (auto &[h, e] : group[g]) {
          Entry &spot = table[(h ^ uint32_t(s)) & tableMask];
          if (spot.key.b)
            break;
          spot = *e;
          ++done;
        }
        placed = done == group[g].size();
        if (placed)
          shift[g] = uint16_t(s);
        else
          for (size_t j = 0; j < done; ++j)
            table[(group[g][j].first ^ uint32_t(s)) & tableMask] = unknown;
      }
      if (!placed)
        break;
    }
    if (placed)
      return true;
  }
  return false;
}
bool fv_student::load(const char *path) {
  unique_ptr<FILE, int (*)(FILE *)> file(fopen(path, "rb"), fclose);
  if (!file)
    return false;
  auto line = [&](string &out) {
    out.clear();
    for (int c; (c = getc(file.get())) != EOF && out.size() < 1024;) {
      if (c == '\n')
        return true;
      out += char(c);
    }
    return false;
  };
  string s;
  if (!line(s) || s != "FVST1" || !line(s) || s.empty() || s.size() > 5)
    return false;
  int words = 0;
  for (char c : s) {
    if (c < '0' || c > '9')
      return false;
    words = words * 10 + (c - '0');
  }
  size = words + 3;
  if (size > 65536)
    return false;
  vector<string> vocabulary{size_t(words)};
  for (string &word : vocabulary)
    if (!line(word) || word.empty())
      return false;
  params.resize(size_t(size) * embedding + networkFloats);
  if (fread(params.data(), sizeof(float), params.size(), file.get()) !=
          params.size() ||
      getc(file.get()) != EOF)
    return false;
  for (float value : params)
    if (!isfinite(value))
      return false;

  unordered_map<string_view, Entry> known;
  auto entry = [&](string_view word) -> Entry & {
    Entry &e = known.try_emplace(word, Entry{{}, 0, unknownID, -1, 0, wNone, 0})
                   .first->second;
    char padded[16] = {};
    memcpy(padded, word.data(), word.size());
    padded[15] = char(word.size());
    memcpy(&e.key, padded, 16);
    return e;
  };
  auto each = [](string_view words, auto &&use) {
    for (int j = 0; !words.empty(); ++j) {
      const size_t end = min(words.find(' '), words.size());
      use(words.substr(0, end), j);
      words.remove_prefix(min(end + 1, words.size()));
    }
  };
  for (size_t j = 0; j < vocabulary.size(); ++j)
    if (vocabulary[j].size() < 16)
      entry(vocabulary[j]).id = int(j) + 3;
    else
      longWords[vocabulary[j]] = int(j) + 3;
  for (const List &list : lists)
    each(list.words, [&](string_view word, int) { entry(word).is |= list.bit; });
  each(numberWords, [&](string_view word, int j) { entry(word).num = int8_t(j); });
  each(tensWords,
       [&](string_view word, int j) { entry(word).tens = int8_t(20 + 10 * j); });
  for (int j = 1; j < wCount; ++j)
    entry(wordNames[j]).word = Word(j);
  vector<Entry> all;
  for (auto &[word, e] : known) {
    e.flags = uint8_t(((e.num >= 0 ? Number : 0) |
                       (e.is & Function ? FunctionWord : 0) |
                       (e.is & Calendar ? Date : 0) | (e.word == wI ? Me : 0)) >>
                      16);
    all.push_back(e);
  }
  if (!buildTable(all))
    return false;
  auto id = [&](string_view word) {
    const auto it = known.find(word);
    return it == known.end() ? unknownID : it->second.id;
  };
  canID = id("can");
  threeID = id("three");
  mondayID = id("monday");
  for (const char mark : string_view(".,?!")) {
    const char text[16] = {mark};
    Token &w = marks[mark & 31];
    w.size = 1;
    w.id = id(string_view(text, 1));
    w.num = -1;
    w.hash = uint32_t(Reader(*this).hashOf(loadKey(text, 1), 1));
    w.flags = Punct | (mark == ',' ? Comma : Stop);
  }

  const float *p = params.data() + size_t(size) * embedding;
  const float *actionEmbedding = p;
  p += actions * 6;
  first.resize(inputs * hidden);
  for (int j = 0; j < hidden; ++j)
    for (int k = 0; k < inputs; ++k)
      first[size_t(k * hidden + j)] = p[j * inputs + k];
  p += inputs * hidden;
  bias1 = p;
  p += hidden;
  for (int j = 0; j < middle; ++j)
    for (int k = 0; k < hidden; ++k)
      second[k * middle + j] = p[j * hidden + k];
  p += hidden * middle;
  bias2 = p;
  p += middle;
  for (int j = 0; j < outputs; ++j) {
    for (int k = 0; k < middle; ++k)
      third[k * 12 + j] = p[j * middle + k];
    bias3[j] = p[outputs * middle + j];
  }
  for (int slot = 0; slot < 2; ++slot)
    for (int action = 0; action < actions; ++action)
      for (int j = 0; j < hidden; ++j) {
        float sum = 0;
        for (int k = 0; k < 6; ++k)
          sum += actionEmbedding[action * 6 + k] *
                 first[size_t((actionColumn + slot * 6 + k) * hidden + j)];
        actionRow[slot][action][j] = sum;
      }
  cache.reset(new float[size_t(cacheRows) * hidden]);
  cacheTag.resize(cacheRows);
  edges.resize(2 * maxTokens + 64 + 16);
  tokens.resize(maxTokens + 1);
  t = tokens.data();
  memo.resize(maxTokens + 1);
  return true;
}

// ---- C interface -----------------------------------------------------------

fv_student *fv_student_open(const char *path) {
  if (!path)
    return nullptr;
  try {
    auto s = make_unique<fv_student>();
    return s->load(path) ? s.release() : nullptr;
  } catch (...) {
    return nullptr;
  }
}
static const char *clean(fv_student *s, const char *text, size_t len,
                         size_t *out_len, bool framed) {
  if (!s || !out_len || (!text && len))
    return nullptr;
  try {
    char *result = s->run(text, len, framed, out_len);
    if (result)
      result[*out_len] = 0; // in case a caller treats it as a C string
    return result;
  } catch (...) {
    return nullptr;
  }
}
const char *fv_student_clean(fv_student *s, const char *text, size_t len,
                             size_t *out_len) {
  return clean(s, text, len, out_len, true);
}
const char *fv_student_clean_line(fv_student *s, const char *text, size_t len,
                                  size_t *out_len) {
  return clean(s, text, len, out_len, false);
}
void fv_student_close(fv_student *s) { delete s; }
