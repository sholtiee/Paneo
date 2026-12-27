#import <Foundation/Foundation.h>
#include "paneo_scene.h"
#include <memory>
#include <string>
#include <cmath>
#include <sys/resource.h>

@protocol PaneoSceneEndpoint
- (void)load:(NSData *)source parameters:(NSData *)params seed:(uint32_t)seed reply:(void (^)(NSString *))reply;
- (void)frame:(double)t width:(double)width height:(double)height x:(double)x y:(double)y
       active:(BOOL)active reply:(void (^)(NSData *, NSString *))reply;
@end

// Independent from the JS cooperative timeout. Discard a wedged service, never the UI.
struct Deadline {
    dispatch_source_t timer;
    Deadline() {
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,
                                       dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0));
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),DISPATCH_TIME_FOREVER,0);
        dispatch_source_set_event_handler(timer, ^{ _exit(70); });
        dispatch_resume(timer);
    }
    ~Deadline() { dispatch_source_cancel(timer); }
};

@interface Scene : NSObject<PaneoSceneEndpoint>
@end

@implementation Scene {
    PaneoScene *_scene;
}
- (void)dealloc { if (_scene) { Deadline deadline; paneo_scene_destroy(_scene); } }

- (void)load:(NSData *)source parameters:(NSData *)params seed:(uint32_t)seed reply:(void (^)(NSString *))reply {
    if (_scene || !source.length || source.length>524288 || !params.length || params.length>65536) {
        reply(@"Invalid scene data"); return;
    }
    std::string js((const char *)source.bytes, source.length), json((const char *)params.bytes, params.length);
    if (js.find('\0')!=std::string::npos || json.find('\0')!=std::string::npos) {
        reply(@"Invalid text"); return;
    }
    Deadline deadline;
    _scene = paneo_scene_create(js.c_str(),json.c_str(),seed);
    if (!_scene) { reply(@"Scene memory limit"); return; }
    const char *error = paneo_scene_error(_scene);
    reply(error && *error ? [NSString stringWithUTF8String:error] : nil);
}

- (void)frame:(double)t width:(double)width height:(double)height x:(double)x y:(double)y
       active:(BOOL)active reply:(void (^)(NSData *, NSString *))reply {
    if (!_scene || !std::isfinite(t) || !std::isfinite(x) || !std::isfinite(y) ||
        !(width>0 && width<=100000 && height>0 && height<=100000)) {
        reply(nil,@"Invalid viewport"); return;
    }
    Deadline deadline;
    auto frame = paneo_scene_frame(_scene,t,width,height,x,y,active);
    if (!frame) {
        reply(nil,[NSString stringWithUTF8String:paneo_scene_error(_scene)]);
        return;
    }
    size_t size=strnlen(frame,524289);
    if (size>524288) { reply(nil,@"Frame limit");return; }
    reply([NSData dataWithBytes:frame length:size],nil);
}
@end

@interface Listener : NSObject<NSXPCListenerDelegate>
@end
@implementation Listener
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection {
    connection.exportedInterface=[NSXPCInterface interfaceWithProtocol:@protocol(PaneoSceneEndpoint)];
    connection.exportedObject=[Scene new];
    [connection resume];
    return YES;
}
@end

int main() {
    @autoreleasepool {
        struct rlimit limit = {256*1024*1024, 256*1024*1024};
        setrlimit(RLIMIT_DATA,&limit);
        Listener *delegate=[Listener new];
        NSXPCListener *listener=[NSXPCListener serviceListener];
        listener.delegate=delegate;
        [listener resume];
        (void)delegate;
    }
}
