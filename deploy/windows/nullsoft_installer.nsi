!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "Win\COM.nsh"
!include "Win\Propkey.nsh"
!include "FileFunc.nsh"

RequestExecutionLevel admin

!macro DemoteShortCut target
    !insertmacro ComHlpr_CreateInProcInstance ${CLSID_ShellLink} ${IID_IShellLink} r0 ""
    ${If} $0 <> 0
        ${IUnknown::QueryInterface} $0 '("${IID_IPersistFile}",.r1)'
        ${If} $1 P<> 0
            ${IPersistFile::Load} $1 '("${target}",1)'
            ${IUnknown::Release} $1 ""
        ${EndIf}
        ${IUnknown::QueryInterface} $0 '("${IID_IPropertyStore}",.r1)'
        ${If} $1 P<> 0
            System::Call '*${SYSSTRUCT_PROPERTYKEY}(${PKEY_AppUserModel_StartPinOption})p.r2'
            System::Call '*${SYSSTRUCT_PROPVARIANT}(${VT_UI4},,&i4 ${APPUSERMODEL_STARTPINOPTION_NOPINONINSTALL})p.r3'
            ${IPropertyStore::SetValue} $1 '($2,$3)'

            System::Call '*$2${SYSSTRUCT_PROPERTYKEY}(${PKEY_AppUserModel_ExcludeFromShowInNewInstall})'
            System::Call '*$3${SYSSTRUCT_PROPVARIANT}(${VT_BOOL},,&i2 ${VARIANT_TRUE})'
            ${IPropertyStore::SetValue} $1 '($2,$3)'

            System::Free $2
            System::Free $3
            ${IPropertyStore::Commit} $1 ""
            ${IUnknown::Release} $1 ""
        ${EndIf}
        ${IUnknown::QueryInterface} $0 '("${IID_IPersistFile}",.r1)'
        ${If} $1 P<> 0
            ${IPersistFile::Save} $1 '("${target}",1)'
            ${IUnknown::Release} $1 ""
        ${EndIf}
        ${IUnknown::Release} $0 ""
    ${EndIf}
!macroend

Name "G-Control 4"
Var StartMenuFolder

InstallDir "$PROGRAMFILES64\G-Control 4"
SetCompressor /SOLID /FINAL lzma

!define MUI_HEADERIMAGE
!define MUI_HEADERIMAGE_BITMAP "${HEADER_BITMAP}"
!define MUI_ICON "${INSTALLER_ICON}"
!define MUI_UNICON "${INSTALLER_ICON}"



!insertmacro MUI_PAGE_INSTFILES

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

Section "Install" SecMain
    SectionIn RO
    StrCpy $INSTDIR "$PROGRAMFILES64\G-Control 4"
    StrCpy $StartMenuFolder "G-Control 4"
    IfFileExists "$INSTDIR\bin\*.*" 0 +3
    MessageBox MB_OK "Uninstall G-Control 4 before reinstalling." /SD IDOK
    Abort
    SetRegView 64
    SetOutPath $INSTDIR
    ; Install payload
    !ifndef APPVERSION
        !error "Missing G-Control release version"
    !endif
    !if ! /FileExists "${DESTDIR}\bin\tools\pxlabs_cli.exe"
        !error "Missing PXLABS CLI"
    !endif
    !if ! /FileExists "${DESTDIR}\bin\tools\wfb-link-monitor\wfb-link-monitor.exe"
        !error "Missing WFB link monitor"
    !endif
    SetOutPath "$INSTDIR\bin"
    File /r /x msvcp140d*.dll /x msvcp140_1d.dll /x msvcp140_2d.dll /x vcruntime140d.dll /x vcruntime140_1d.dll /x concrt140d.dll /x ucrtbased.dll /x G-Control-before-review.exe /x ${EXENAME}.pdb /x ${EXENAME}.lib /x ${EXENAME}.exp "${DESTDIR}\bin\*.*"
    SetOutPath "$INSTDIR\qml"
    File /r "${DESTDIR}\qml\*.*"
    SetOutPath "$INSTDIR\plugins"
    File /r /x qsqlibase.dll /x qsqlmimer.dll /x qsqloci.dll /x qsqlpsql.dll "${DESTDIR}\plugins\*.*"
    SetOutPath "$INSTDIR\translations"
    File /r "${DESTDIR}\translations\*.*"
    ; The Windows GStreamer loader resolves these paths relative to bin.
    SetOutPath "$INSTDIR\lib\gstreamer-1.0"
    File "${DESTDIR}\lib\gstreamer-1.0\*.dll"
    SetOutPath "$INSTDIR\lib\gio\modules"
    File "${DESTDIR}\lib\gio\modules\*.dll"
    SetOutPath "$INSTDIR\libexec\gstreamer-1.0"
    File "${DESTDIR}\libexec\gstreamer-1.0\gst-plugin-scanner.exe"
    File "${DESTDIR}\libexec\gstreamer-1.0\gst-ptp-helper.exe"
    SetOutPath "$INSTDIR\etc\ssl\certs"
    File "${DESTDIR}\etc\ssl\certs\ca-certificates.crt"
    SetOutPath "$INSTDIR"

    ; Create uninstaller and ARP data
    WriteUninstaller "$INSTDIR\${EXENAME}-Uninstall.exe"
    WriteRegStr   HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4" "DisplayName"    "G-Control 4"
    WriteRegStr   HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4" "UninstallString" "$\"$INSTDIR\${EXENAME}-Uninstall.exe$\""
    WriteRegStr   HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4" "DisplayIcon"     "$INSTDIR\bin\${EXENAME}.exe"
    WriteRegStr   HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4" "InstallLocation" "$INSTDIR"
    WriteRegDWORD HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4" "NoModify" 1
    WriteRegDWORD HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4" "NoRepair" 1
    !ifdef ORGNAME
        WriteRegStr HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4" "Publisher" "PXLABS"
    !endif
    !ifdef APPVERSION
        WriteRegStr HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4" "DisplayVersion" "${APPVERSION}"
    !endif

    ; Windows keeps the last 5 crash dumps, as in the original installer
    WriteRegDWORD     HKLM "SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\${EXENAME}.exe" "DumpCount" 5
    WriteRegDWORD     HKLM "SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\${EXENAME}.exe" "DumpType" 1
    WriteRegExpandStr HKLM "SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\${EXENAME}.exe" "DumpFolder" "%LOCALAPPDATA%\PXLABS\G-Control4\CrashDumps"

    SetRegView lastused
SectionEnd

Section "Uninstall"
    SetRegView 64
    SetShellVarContext all
    StrCpy $StartMenuFolder "G-Control 4"
    StrCmp $INSTDIR "$PROGRAMFILES64\G-Control 4" +2
    Abort
    RMDir /r /REBOOTOK "$INSTDIR\bin"
    RMDir /r /REBOOTOK "$INSTDIR\qml"
    RMDir /r /REBOOTOK "$INSTDIR\plugins"
    RMDir /r /REBOOTOK "$INSTDIR\translations"
    Delete "$INSTDIR\lib\gstreamer-1.0\*.dll"
    Delete "$INSTDIR\lib\gio\modules\*.dll"
    Delete "$INSTDIR\libexec\gstreamer-1.0\gst-plugin-scanner.exe"
    Delete "$INSTDIR\libexec\gstreamer-1.0\gst-ptp-helper.exe"
    Delete "$INSTDIR\etc\ssl\certs\ca-certificates.crt"
    RMDir "$INSTDIR\lib\gstreamer-1.0"
    RMDir "$INSTDIR\lib\gio\modules"
    RMDir "$INSTDIR\lib\gio"
    RMDir "$INSTDIR\lib"
    RMDir "$INSTDIR\libexec\gstreamer-1.0"
    RMDir "$INSTDIR\libexec"
    RMDir "$INSTDIR\etc\ssl\certs"
    RMDir "$INSTDIR\etc\ssl"
    RMDir "$INSTDIR\etc"
    Delete "$INSTDIR\${EXENAME}-Uninstall.exe"
    RMDir "$INSTDIR"
    Delete "$SMPROGRAMS\$StartMenuFolder\G-Control 4.lnk"
    Delete "$SMPROGRAMS\$StartMenuFolder\G-Control 4 (GPU Safe Mode).lnk"
    RMDir "$SMPROGRAMS\$StartMenuFolder"
    Delete "$DESKTOP\G-Control 4.lnk"
    DeleteRegKey HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\G-Control 4"
    DeleteRegKey HKLM "SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\${EXENAME}.exe"
SectionEnd

Section "Create Start Menu Shortcuts"
    SetRegView 64
    SetShellVarContext all
    CreateShortCut "$DESKTOP\G-Control 4.lnk" "$INSTDIR\bin\${EXENAME}.exe"
    CreateDirectory "$SMPROGRAMS\$StartMenuFolder"

        CreateShortCut "$SMPROGRAMS\$StartMenuFolder\G-Control 4.lnk" "$INSTDIR\bin\${EXENAME}.exe" "" "$INSTDIR\bin\${EXENAME}.exe" 0
        CreateShortCut "$SMPROGRAMS\$StartMenuFolder\G-Control 4 (GPU Safe Mode).lnk" "$INSTDIR\bin\${EXENAME}.exe" "-swrast" "$INSTDIR\bin\${EXENAME}.exe" 0
        !insertmacro DemoteShortCut "$SMPROGRAMS\$StartMenuFolder\G-Control 4 (GPU Safe Mode).lnk"
SectionEnd
