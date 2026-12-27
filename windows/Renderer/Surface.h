#pragma once
#include <algorithm>
#include <cmath>
#include <string>
namespace paneo {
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
