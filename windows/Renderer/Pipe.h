#pragma once
#include <windows.h>
#include <cstdint>
#include <string>
namespace wire {
struct Frame { double time,width,height,x,y; int active; };
inline bool transfer(HANDLE pipe, void *memory, DWORD size, bool write) {
    auto p=static_cast<char*>(memory);
    while(size) {
        DWORD n=0;
        BOOL ok=write?WriteFile(pipe,p,size,&n,nullptr):ReadFile(pipe,p,size,&n,nullptr);
        if(!ok || !n) return false;
        size-=n;
        p+=n;
    }
    return true;
}
inline bool send(HANDLE pipe,const std::string& value) {
    DWORD n=static_cast<DWORD>(value.size());
    return transfer(pipe,&n,4,true) && transfer(pipe,const_cast<char*>(value.data()),n,true);
}
inline bool receive(HANDLE pipe,std::string& value,DWORD limit=524288) {
    DWORD n=0;
    if(!transfer(pipe,&n,4,false) || n>limit) return false;
    value.resize(n);
    return transfer(pipe,value.data(),n,false);
}
}
