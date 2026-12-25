// PXLABS integration — additive file, do not modify existing QGC code
#pragma once

#include <QProcess>

#ifdef Q_OS_WIN
#include <qt_windows.h>

#include <memory>
#include <vector>
#endif

/// Windows: a child process inherits EVERY inheritable handle, also G-Control's open video socket
/// (UDP 5600, opened by GStreamer). When the video restarts, the copy in a running helper (map-live,
/// nav-watch, ...) keeps the old socket bound; it gets the packets and the new receiver gets none:
/// "WAITING FOR VIDEO" for ever (2026-12-25). So a helper gets its own stdin / stdout / stderr only.
/// Call once, before start().
inline void pxlabsInheritOnlyStdio(QProcess* process)
{
#ifdef Q_OS_WIN
    struct State {
        std::vector<char>   attributes;
        std::vector<HANDLE> handles;
        STARTUPINFOEXW      info {};
        bool                ready = false;
        void clear() { if (ready) { DeleteProcThreadAttributeList(info.lpAttributeList); ready = false; } }
        ~State() { clear(); }
    };
    auto state = std::make_shared<State>();
    process->setCreateProcessArgumentsModifier([state](QProcess::CreateProcessArguments* args) {
        State& s = *state;
        s.clear();
        s.handles.clear();
        const HANDLE stdio[] = { args->startupInfo->hStdInput, args->startupInfo->hStdOutput, args->startupInfo->hStdError };
        for (const HANDLE h : stdio) {
            bool known = (h == nullptr) || (h == INVALID_HANDLE_VALUE);
            for (const HANDLE have : s.handles) {
                known = known || (have == h);
            }
            if (!known) {
                s.handles.push_back(h);
            }
        }
        if (!args->inheritHandles) {
            return;
        }
        if (s.handles.empty()) {
            args->inheritHandles = false;  // nothing to pass on
            return;
        }
        SIZE_T size = 0;
        InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
        s.attributes.resize(size);
        s.info = {};
        s.info.StartupInfo = *reinterpret_cast<STARTUPINFOW*>(args->startupInfo);
        s.info.StartupInfo.cb = sizeof(STARTUPINFOEXW);
        s.info.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(s.attributes.data());
        if (!InitializeProcThreadAttributeList(s.info.lpAttributeList, 1, 0, &size)) {
            qWarning("PXLABS: helper gets no handles (attribute list failed): it will not answer");
            args->inheritHandles = false;  // a failed helper is visible; a lost video port is not
            return;
        }
        s.ready = true;
        if (!UpdateProcThreadAttribute(s.info.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, s.handles.data(),
                                       s.handles.size() * sizeof(HANDLE), nullptr, nullptr)) {
            qWarning("PXLABS: helper gets no handles (handle list refused): it will not answer");
            args->inheritHandles = false;
            return;
        }
        args->startupInfo = reinterpret_cast<Q_STARTUPINFO*>(&s.info.StartupInfo);
        args->flags |= EXTENDED_STARTUPINFO_PRESENT;
    });
#else
    Q_UNUSED(process)
#endif
}
