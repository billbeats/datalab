#ifdef __cplusplus
extern "C" {
#endif
/// Finds the key of a mono song, handed over in stretches.
typedef struct KeySearch KeySearch;
KeySearch *key_search_new(unsigned int sampleRate);
void key_search_add(KeySearch *search, const float *samples, unsigned int count);
/// The key as "Am" or "Bb", or NULL for silence. Frees the search.
const char *key_search_finish(KeySearch *search);
#ifdef __cplusplus
}
#endif
