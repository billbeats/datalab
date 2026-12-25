#include "include/CKeyFinder.h"
#include "keyfinder.h"
#include <cmath>

struct KeySearch {
    KeyFinder::KeyFinder finder;
    KeyFinder::Workspace work;
    unsigned int rate;
    bool failed;
};

KeySearch *key_search_new(unsigned int rate) {
    auto search = new KeySearch();
    search->rate = rate;
    search->failed = false;
    return search;
}

void key_search_add(KeySearch *search, const float *samples, unsigned int count) {
    if (search->failed || count == 0) return;
    try {
        KeyFinder::AudioData audio;
        audio.setFrameRate(search->rate);
        audio.setChannels(1);
        audio.addToSampleCount(count);
        for (unsigned int i = 0; i < count; i++) audio.setSample(i, std::isfinite(samples[i]) ? samples[i] : 0);
        search->finder.progressiveChromagram(audio, search->work);
    } catch (...) { search->failed = true; }
}

const char *key_search_finish(KeySearch *search) {
    static const char *names[] = {"A", "Am", "Bb", "Bbm", "B", "Bm", "C", "Cm", "Db", "Dbm", "D", "Dm",
                                  "Eb", "Ebm", "E", "Em", "F", "Fm", "Gb", "Gbm", "G", "Gm", "Ab", "Abm"};
    const char *name = nullptr;
    try {
        if (!search->failed) {
            search->finder.finalChromagram(search->work);
            int key = search->finder.keyOfChromagram(search->work);
            if (key >= 0 && key < 24) name = names[key];
        }
    } catch (...) {}
    delete search;
    return name;
}
