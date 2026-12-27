#pragma once
#include <algorithm>
#include <cmath>
#include <string>
#include <vector>
#include <limits>
namespace paneo {
// All checks happen before narrowing JSON doubles to Direct2D floats.
inline bool validExtent(double n) { return std::isfinite(n) && n>=0 && n<=1e6; }
inline bool validOpacity(double n) { return std::isfinite(n) && n>=0 && n<=1; }
// Read frame delays once, then trim against the original timeline. Frame i
// is visible on [end[i-1],end[i]); drawing still composites earlier patches.
struct GifTimeline {
    std::vector<double> ends;
    double start=0, stop=0;
    void append(unsigned centiseconds) {
        ends.push_back((ends.empty()?0.:ends.back()) + (centiseconds>1?centiseconds*.01:.1));
    }
    bool trim(double from,double to) {
        start=from;
        if(ends.empty()) return false;
        stop=to==0 ? ends.back() : std::min(to,ends.back());
        return std::isfinite(start) && std::isfinite(to) && start>=0 && start<stop;
    }
    unsigned frame(double elapsed,bool loop) const {
        const double span=stop-start;
        const double offset=loop ? std::fmod(elapsed,span) : elapsed;
        const double position=std::min(start+offset,std::nextafter(stop,start));
        return unsigned(std::upper_bound(ends.begin(),ends.end(),position)-ends.begin());
    }
};
inline double effectiveFps(double manual,bool automatic,bool battery,double refresh) {
    return automatic?std::min(battery?15.:60.,refresh>1?refresh:30.):manual;
}
inline double renderScale(double manual,double width,double height,bool battery) {
    if(manual>0) return std::clamp(manual,.25,1.);
    const double budget=battery?1280.*720.:1920.*1080.;
    return std::min(1.,std::sqrt(budget/std::max(1.,width*height)));
}
struct Box { double x=0,y=0,w=0,h=0; };
inline Box unite(Box a, Box b) {
    double x=std::min(a.x,b.x), y=std::min(a.y,b.y);
    return {x,y,std::max(a.x+a.w,b.x+b.w)-x,std::max(a.y+a.h,b.y+b.h)-y};
}
// Fit once into the whole desktop, then translate that rectangle into each viewport.
inline Box project(Box world, Box surface, double width, double height, const std::wstring& fit, double ax=.5, double ay=.5) {
    if(width<=0 || height<=0) return {};
    auto w=world.w, h=world.h;
    if(fit!=L"stretch"){
        double k=fit==L"contain"?std::min(w/width,h/height):std::max(w/width,h/height);
        w=width*k; h=height*k;
    }
    return {world.x-surface.x+(world.w-w)*ax,world.y-surface.y+(world.h-h)*ay,w,h};
}
// Do not acknowledge an asynchronous media load as a displayed wallpaper.
// Paused/offline groups do not delay other active monitors.
enum class Playback { stopped, paused, loading, playing };
struct Presentation {
    bool any=false, active=false, waiting=false;
    void include(bool connected,bool running,bool displayed) {
        any|=connected;
        active|=connected && running;
        waiting|=connected && running && !displayed;
    }
    Playback state() const {
        if(!any) return Playback::stopped;
        if(!active) return Playback::paused;
        return waiting ? Playback::loading : Playback::playing;
    }
};
struct Clock {
    double elapsed=0, last=-1;
    void tick(double now, bool paused, double rate) {
        if(!paused && last>=0) elapsed+=std::clamp(now-last,0.,.25)*rate;
        last=paused?-1:now;
    }
};
}
