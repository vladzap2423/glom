Unicode true
RequestExecutionLevel user
ManifestDPIAware true
SetCompressor /SOLID lzma
AllowSkipFiles off
!include MUI2.nsh
!include FileFunc.nsh
!include x64.nsh
!addplugindir /x86-unicode "${PLUGINS}"
!define ARP "Software\Microsoft\Windows\CurrentVersion\Uninstall\Glom"
!define TARGET "$LOCALAPPDATA\Programs\Glom"
Name "Glom"
OutFile "${OUTPUT}"
InstallDir "${TARGET}"
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "Glom"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "FileDescription" "Установка Glom для Windows x64"
VIAddVersionKey "LegalCopyright" "Glom"
!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN "$INSTDIR\Glom.exe"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Russian"

!macro CheckIdle cancelAction
  retry:
  StrCpy $2 20
  wait_process:
  nsProcess::_FindProcess "Glom.exe"
  Pop $0
  nsProcess::_Unload
  ; nsProcess code 603 means the process was not found. On any other
  ; result require a retry, even if the only window is the tray icon.
  StrCmp $0 603 0 wait_again
  nsProcess::_FindProcess "PingVela.exe"
  Pop $0
  nsProcess::_Unload
  StrCmp $0 603 done
  wait_again:
  Sleep 250
  IntOp $2 $2 - 1
  IntCmp $2 0 prompt prompt wait_process
  prompt:
  MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "Закройте Glom и предыдущую версию приложения, включая значок в области уведомлений, и нажмите «Повторить»." /SD IDCANCEL IDRETRY retry
  SetErrorLevel 2
  ${cancelAction}
  done:
  ClearErrors
!macroend

Var RemoveFrom
!macro RemovePackage root
  StrCpy $RemoveFrom "${root}"
  !include /CHARSET=UTF8 "${LIST}"
  Delete "$RemoveFrom\Uninstall.exe"
  RMDir "$RemoveFrom"
!macroend

!macro Init
  SetShellVarContext current
  StrCpy $INSTDIR "${TARGET}"
  System::Call 'kernel32::CreateMutexW(p 0, i 0, w "Local\Glom.Setup") p .r0 ?e'
  Pop $1
  ${If} $0 == 0
  ${OrIf} $1 == 183
    MessageBox MB_OK|MB_ICONSTOP "Другой установщик Glom уже запущен." /SD IDOK
    Abort
  ${EndIf}
!macroend

Var Smoke
Function .onInit
  !insertmacro Init
  ; Silent QA installs use a fixed, separate directory and never register or launch.
  IfSilent 0 normal
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/PVSMOKE" $1
  IfErrors normal
  StrCpy $Smoke 1
  StrCpy $INSTDIR "$LOCALAPPDATA\Programs\Glom-Installer-Smoke"
  normal:
  ClearErrors
  ${IfNot} ${RunningX64}
    MessageBox MB_OK|MB_ICONSTOP "Glom требует 64-разрядную версию Windows." /SD IDOK
    Abort
  ${EndIf}
FunctionEnd

Function un.onInit
  !insertmacro Init
FunctionEnd

Var Stage
Var Backup
Var Previous
Var Legacy
Section "Glom"
  StrCmp $Smoke 1 +2
  Call EnsureClosed
  IfErrors failed
  ; Extract beside the installation so both renames stay on one volume.
  ; A failed extraction leaves the installed version intact.
  CreateDirectory "$LOCALAPPDATA\Programs"
  GetTempFileName $Stage "$LOCALAPPDATA\Programs"
  IfErrors failed
  Delete "$Stage"
  SetOutPath "$Stage"
  IfErrors failed
!ifdef DELTA_FROM
  StrCmp $Smoke 1 0 normal_delta
  IfFileExists "$INSTDIR\smoke-install.txt" apply_delta failed
  normal_delta:
  ReadRegStr $0 HKCU "${ARP}" "DisplayVersion"
  StrCmp $0 "${DELTA_FROM}" 0 failed
  ReadRegStr $0 HKCU "${ARP}" "InstallLocation"
  StrCmp $0 "$INSTDIR" 0 failed
  apply_delta:
  InitPluginsDir
  File "/oname=$PLUGINSDIR\apply.exe" "${DELTA_HELPER}"
  File "/oname=$PLUGINSDIR\blocks.bin" "${DELTA_PATCH}"
  IfErrors failed
  ExecWait '"$PLUGINSDIR\apply.exe" "$INSTDIR" "$Stage" "$PLUGINSDIR\blocks.bin"' $0
  IfErrors delta_failed
  StrCmp $0 0 delta_ok
  delta_failed:
  StrCmp $Smoke 1 failed
  Exec '"$INSTDIR\Glom.exe" --pv-full-update'
  Goto failed
  delta_ok:
!else
!ifdef PV_WINDOWS_HOST
  File /r "${APPDIR}\*"
!else
  File /r "${APPDIR}/*"
!endif
!endif
  StrCmp $Smoke 1 smoke_manifest
  WriteUninstaller "$Stage\Uninstall.exe"
  Goto staged
  smoke_manifest:
  FileOpen $0 "$Stage\smoke-install.txt" w
  FileWrite $0 "${VERSION}"
  FileClose $0
  staged:
  IfErrors failed
  SetOutPath "$LOCALAPPDATA\Programs"
  StrCpy $Previous "$INSTDIR"
  IfFileExists "$INSTDIR\*.*" current_install
  StrCmp $Smoke 1 smoke_legacy
  ReadRegStr $0 HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PingVela" "InstallLocation"
  StrCmp $0 "$LOCALAPPDATA\Programs\PingVela" 0 activate
  StrCpy $Previous "$LOCALAPPDATA\Programs\PingVela"
  IfFileExists "$Previous\Uninstall.exe" 0 foreign
  IfFileExists "$Previous\PingVela.exe" 0 foreign
  StrCpy $Legacy 1
  Goto validated
  smoke_legacy:
  IfFileExists "$INSTDIR-Previous\smoke-install.txt" 0 activate
  StrCpy $Previous "$INSTDIR-Previous"
  IfFileExists "$Previous\PingVela.exe" 0 foreign
  StrCpy $Legacy 1
  Goto validated
  current_install:
  StrCmp $Smoke 1 0 registered
  IfFileExists "$INSTDIR\smoke-install.txt" validated foreign
  registered:
  IfFileExists "$INSTDIR\Uninstall.exe" 0 foreign
  IfFileExists "$INSTDIR\Glom.exe" 0 foreign
  ReadRegStr $0 HKCU "${ARP}" "InstallLocation"
  StrCmp $0 "$INSTDIR" 0 foreign
  validated:
  StrCmp $Smoke 1 +2
  Call EnsureClosed
  IfErrors failed
  GetTempFileName $Backup "$LOCALAPPDATA\Programs"
  IfErrors failed
  Delete "$Backup"
  Rename "$Previous" "$Backup"
  IfErrors failed
  activate:
  Rename "$Stage" "$INSTDIR"
  IfErrors rollback
  ; Check the new executable, renderer and pinned Direct binary before committing.
  InitPluginsDir
  ClearErrors
  ExecWait '"$INSTDIR\Glom.exe" --pv-health --user-data-dir="$PLUGINSDIR\probe"' $0
  IfErrors unhealthy
  StrCmp $0 0 healthy
  unhealthy:
  Sleep 500
  ClearErrors
  Rename "$INSTDIR" "$Stage"
  IfErrors recovery_failed
  Goto rollback
  recovery_failed:
  MessageBox MB_OK|MB_ICONSTOP "Не удалось восстановить приложение. Предыдущая версия сохранена в $Backup." /SD IDOK
  SetErrorLevel 4
  Abort
  healthy:
  StrCmp $Backup "" shortcuts
  StrCmp $Smoke 1 0 +2
  Delete "$Backup\smoke-install.txt"
  StrCmp $Legacy 1 0 remove_known
  Delete "$Backup\PingVela.exe"
  Delete "$Backup\resources\pingvela-direct.exe"
  remove_known:
  !insertmacro RemovePackage "$Backup"
  IfFileExists "$Backup\*.*" 0 shortcuts
  MessageBox MB_OK "Файлы из предыдущей установки сохранены в папке $Backup." /SD IDOK
  shortcuts:
  StrCmp $Smoke 1 smoke_done
  SetOutPath "$INSTDIR"
  CreateShortcut "$SMPROGRAMS\Glom.lnk" "$INSTDIR\Glom.exe"
  CreateShortcut "$DESKTOP\Glom.lnk" "$INSTDIR\Glom.exe"
  WriteRegStr HKCU "${ARP}" "DisplayName" "Glom"
  WriteRegStr HKCU "${ARP}" "Publisher" "Glom"
  WriteRegStr HKCU "${ARP}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${ARP}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${ARP}" "DisplayIcon" "$INSTDIR\Glom.exe"
  WriteRegStr HKCU "${ARP}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${ARP}" "NoModify" 1
  WriteRegDWORD HKCU "${ARP}" "NoRepair" 1
  StrCmp $Legacy 1 0 finish
  ReadRegStr $1 HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "PingVela"
  StrCmp $1 '"$LOCALAPPDATA\Programs\PingVela\PingVela.exe" --tray' 0 legacy_links
  ClearErrors
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Glom" '"$INSTDIR\Glom.exe" --tray'
  IfErrors legacy_links
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "PingVela"
  legacy_links:
  Delete "$SMPROGRAMS\PingVela.lnk"
  Delete "$DESKTOP\PingVela.lnk"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\PingVela"
  Goto finish
  rollback:
  StrCmp $Backup "" failed
  ClearErrors
  Rename "$Backup" "$Previous"
  IfErrors recovery_failed
  StrCmp $Smoke 1 failed
  IfSilent 0 failed
  StrCmp $Legacy 1 0 +3
  Exec '"$Previous\PingVela.exe"'
  Goto failed
  Exec '"$INSTDIR\Glom.exe"'
  Goto failed
  foreign:
  MessageBox MB_OK|MB_ICONSTOP "Папка Glom занята. Проверьте её содержимое перед установкой." /SD IDOK
  failed:
  SetOutPath "$TEMP"
  StrCmp $Stage "" +2
  RMDir /r "$Stage"
  SetErrorLevel 3
  Abort "Ошибка установки Glom. Проверьте свободное место и доступ к папке приложения."
  finish:
  IfSilent 0 done_update
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/PVUPDATE" $1
  IfErrors done_update
  ClearErrors
  ${GetOptions} $0 "/PVTRAY" $1
  IfErrors foreground
  Exec '"$INSTDIR\Glom.exe" --tray'
  Goto done_update
  foreground:
  Exec '"$INSTDIR\Glom.exe"'
  done_update:
  smoke_done:
SectionEnd

Section "Uninstall"
  !insertmacro CheckIdle Abort
  ; Never take a removal path from a command-line or registry override.
  StrCpy $INSTDIR "${TARGET}"
  IfFileExists "$INSTDIR\Uninstall.exe" +2
  Abort
  ReadRegStr $0 HKCU "${ARP}" "InstallLocation"
  StrCmp $0 "$INSTDIR" +2
  Abort
  SetOutPath "$TEMP"
  Delete "$SMPROGRAMS\Glom.lnk"
  Delete "$DESKTOP\Glom.lnk"
  ReadRegStr $0 HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Glom"
  StrCmp $0 '"$INSTDIR\Glom.exe" --tray' 0 +2
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Glom"
  DeleteRegKey HKCU "${ARP}"
  !insertmacro RemovePackage "$INSTDIR"
SectionEnd

Function EnsureClosed
  !insertmacro CheckIdle "Goto busy"
  Return
  busy:
  SetErrors
FunctionEnd
