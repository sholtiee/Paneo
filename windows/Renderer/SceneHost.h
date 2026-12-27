#pragma once
#include "Pipe.h"
#include <userenv.h>
#include <sddl.h>
#include <aclapi.h>
#include <winrt/base.h>
#include <thread>
#include <atomic>
#include <filesystem>
#include <fstream>
#include <vector>
#include <stdexcept>
namespace paneo {
namespace fs=std::filesystem;
inline void require(bool ok,const char* message) {
    if(!ok) throw std::runtime_error(message);
}
inline std::string readBounded(const fs::path& path, size_t limit) {
    std::ifstream in(path,std::ios::binary|std::ios::ate);
    require(in && in.tellg()>=0 && static_cast<size_t>(in.tellg())<=limit,"Bad input size");
    std::string bytes(static_cast<size_t>(in.tellg()),0);
    in.seekg(0);
    require(bool(in.read(bytes.data(),bytes.size())) && bytes.find('\0')==std::string::npos,"Invalid input");
    if(bytes.compare(0,3,"\xef\xbb\xbf")==0) bytes.erase(0,3);
    return bytes;
}
struct Isolation {
    PSID sid=nullptr;
    Isolation() {
        const wchar_t* name=L"Paneo.LocalScene.1";
        HRESULT result=CreateAppContainerProfile(name,L"Paneo Scenes",L"Offline wallpaper scenes",nullptr,0,&sid);
        if(result==HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS))
            result=DeriveAppContainerSidFromAppContainerName(name,&sid);
        require(SUCCEEDED(result) && sid,"AppContainer unavailable");
    }
    ~Isolation(){ FreeSid(sid); }
};
struct LaunchAttributes {
    std::vector<char> memory;
    LPPROC_THREAD_ATTRIBUTE_LIST list=nullptr;
    LaunchAttributes() {
        SIZE_T size=0;
        InitializeProcThreadAttributeList(nullptr,2,0,&size);
        memory.resize(size);
        list=reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(memory.data());
        winrt::check_bool(InitializeProcThreadAttributeList(list,2,0,&size));
    }
    ~LaunchAttributes(){DeleteProcThreadAttributeList(list);}
};
class SceneHost {
    winrt::handle output,input,job,process,done;
    std::atomic<ULONGLONG> deadline{0};
    std::thread guard;
    // Grant only this container read/execute access to the installed, non-writable worker image.
    static void allowImage(const fs::path& image,PSID sid) {
        PACL old=nullptr, updated=nullptr;
        PSECURITY_DESCRIPTOR sd=nullptr;
        auto name=const_cast<wchar_t*>(image.c_str());
        winrt::check_win32(GetNamedSecurityInfoW(name,SE_FILE_OBJECT,DACL_SECURITY_INFORMATION,nullptr,nullptr,&old,nullptr,&sd));
        EXPLICIT_ACCESSW access{};
        access.grfAccessPermissions=FILE_GENERIC_READ|FILE_GENERIC_EXECUTE;
        access.grfAccessMode=SET_ACCESS;
        access.Trustee.TrusteeForm=TRUSTEE_IS_SID;
        access.Trustee.ptstrName=static_cast<LPWSTR>(sid);
        DWORD result=SetEntriesInAclW(1,&access,old,&updated);
        if(!result) result=SetNamedSecurityInfoW(name,SE_FILE_OBJECT,DACL_SECURITY_INFORMATION,nullptr,nullptr,updated,nullptr);
        LocalFree(updated); LocalFree(sd);
        winrt::check_win32(result);
    }
public:
    SceneHost(const fs::path& path,const std::string& parameters) {
        auto src=readBounded(path,524288);
        require(parameters.size()<=65536,"Too many parameters");
        Isolation sandbox;
        wchar_t self[32768];
        winrt::check_bool(GetModuleFileNameW(nullptr,self,32768));
        auto image=fs::path(self).parent_path()/L"Paneo.Scene.exe";
        allowImage(image,sandbox.sid);
        SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE};
        winrt::handle fromParent,toParent;
        winrt::check_bool(CreatePipe(fromParent.put(),output.put(),&sa,0));
        winrt::check_bool(CreatePipe(input.put(),toParent.put(),&sa,0));
        winrt::check_bool(SetHandleInformation(output.get(),HANDLE_FLAG_INHERIT,0));
        winrt::check_bool(SetHandleInformation(input.get(),HANDLE_FLAG_INHERIT,0));
        HANDLE inherited[]{fromParent.get(),toParent.get()};
        SECURITY_CAPABILITIES sc{};
        sc.AppContainerSid=sandbox.sid;
        LaunchAttributes attr;
        winrt::check_bool(UpdateProcThreadAttribute(attr.list,0,PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES,&sc,sizeof sc,nullptr,nullptr));
        winrt::check_bool(UpdateProcThreadAttribute(attr.list,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,inherited,sizeof inherited,nullptr,nullptr));
        STARTUPINFOEXW si{};
        si.StartupInfo.cb=sizeof si;
        si.lpAttributeList=attr.list;
        PROCESS_INFORMATION pi{};
        job.attach(CreateJobObjectW(nullptr,nullptr));
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
        limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE|JOB_OBJECT_LIMIT_PROCESS_MEMORY|JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
        limits.ProcessMemoryLimit=128*1024*1024;
        limits.BasicLimitInformation.ActiveProcessLimit=1;
        winrt::check_bool(SetInformationJobObject(job.get(),JobObjectExtendedLimitInformation,&limits,sizeof limits));
        std::wstring cmd=L"\""+image.wstring()+L"\" "+std::to_wstring(reinterpret_cast<uintptr_t>(inherited[0]))+
            L" "+std::to_wstring(reinterpret_cast<uintptr_t>(inherited[1]));
        winrt::check_bool(CreateProcessW(image.c_str(),cmd.data(),nullptr,nullptr,TRUE,
            EXTENDED_STARTUPINFO_PRESENT|CREATE_SUSPENDED|CREATE_NO_WINDOW,nullptr,nullptr,&si.StartupInfo,&pi));
        process.attach(pi.hProcess);
        winrt::handle primary{pi.hThread};
        if(!AssignProcessToJobObject(job.get(),process.get())) { TerminateProcess(process.get(),1); throw std::runtime_error("Worker job failed"); }
        fromParent.close(); toParent.close();
        done.attach(CreateEventW(nullptr,TRUE,FALSE,nullptr));
        winrt::check_bool(done.get()!=nullptr);
        ResumeThread(primary.get());
        deadline=GetTickCount64()+4000;
        guard=std::thread([this]{
            while(WaitForSingleObject(done.get(),100)==WAIT_TIMEOUT){
                auto end=deadline.load();
                if(end && GetTickCount64()>end){TerminateJobObject(job.get(),1);break;}
            }
        });
        if(!wire::send(output.get(),src) || !wire::send(output.get(),parameters)){
            close(); throw std::runtime_error("Worker launch failed");
        }
        deadline=0;
    }
    void close(){
        SetEvent(done.get());
        if(guard.joinable()) guard.join();
        job.close();
    }
    ~SceneHost(){close();}
    std::string frame(wire::Frame f){
        deadline=GetTickCount64()+1000;
        std::string s;
        require(wire::transfer(output.get(),&f,sizeof f,true) && wire::receive(input.get(),s) && !s.empty(),"Worker stopped");
        deadline=0;
        if(s.front()=='!') throw std::runtime_error(s.substr(1,1024));
        return s;
    }
};
}
