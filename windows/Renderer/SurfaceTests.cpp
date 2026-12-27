#include "Surface.h"
#include <iostream>
using namespace paneo;
int main() {
    Box left{-1080,-420,1080,1920}, right{0,0,3840,2160};
    Box world=unite(left,right);
    if(world.w!=4920 || world.h!=2580) return 1;
    for(auto fit:{L"cover",L"contain",L"stretch"}) {
        auto a=project(world,left,1920,1080,fit);
        auto b=project(world,right,1920,1080,fit);
        if(std::abs(a.x-b.x-left.w)>1e-8 || std::abs(a.y-b.y-420)>1e-8 || a.w!=b.w) return 2;
    }
    for(int hz:{30,60,144}){
        Clock c;
        for(int i=0;i<=hz*10;++i) c.tick(i/double(hz),false,1.5);
        c.tick(11,true,1.5);
        c.tick(3600,false,1.5);
        if(std::abs(c.elapsed-15)>1e-8) return 3;
    }
    Presentation status;
    status.include(false,false,false);
    if(status.state()!=Playback::stopped) return 4;
    status.include(true,false,false);
    if(status.state()!=Playback::paused) return 5;
    status.include(true,true,true);
    if(status.state()!=Playback::playing) return 6;
    status.include(true,true,false);
    if(status.state()!=Playback::loading) return 7;
    status.include(true,true,true);
    if(status.state()!=Playback::loading) return 8;
    if(validOpacity(-1e-14) || validOpacity(1+1e-14) || !validOpacity(0) || !validOpacity(1)) return 9;
    if(validExtent(-1) || validExtent(std::numeric_limits<double>::quiet_NaN()) || !validExtent(0)) return 10;
    GifTimeline gif;
    for(unsigned delay:{10,40,25,25}) gif.append(delay);
    if(!gif.trim(.25,.75) || gif.frame(0,true)!=1 || gif.frame(.26,true)!=2) return 11;
    if(gif.frame(.5,true)!=1 || gif.frame(36.5,false)!=2) return 12;
    if(gif.trim(1.,0) || gif.trim(.5,.4) || !gif.trim(0.,0) || gif.frame(1.,false)!=3) return 13;
    if(renderScale(0,3840,2160,false)!=.5 || renderScale(0,960,640,true)!=1 ||
       renderScale(.75,3840,2160,true)!=.75) return 14;
    if(effectiveFps(45,true,true,144)!=15 || effectiveFps(45,true,false,120)!=60 ||
       effectiveFps(45,true,false,30)!=30 || effectiveFps(45,false,true,60)!=45) return 15;
    std::cout<<"Synthetic projections, refresh rates and suspend passed\n";
}
