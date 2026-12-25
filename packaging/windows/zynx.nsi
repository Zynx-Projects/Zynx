; SPDX-License-Identifier: MIT OR Apache-2.0
; Zynx Windows x64 NSIS Installer (stock NSIS 3.x, zero third-party plugins)
; Uses RequestExecutionLevel user (asInvoker) with explicit runas relaunch for AllUsers.

Unicode true
ManifestDPIAware true
SetCompressor /SOLID lzma
RequestExecutionLevel user

!ifndef VERSION
  !error "VERSION must be defined (e.g. /DVERSION=0.2.3)"
!endif
!ifndef VIPRODUCTVERSION
  !error "VIPRODUCTVERSION must be defined (e.g. /DVIPRODUCTVERSION=0.2.3.0)"
!endif
!ifndef STAGEDIR
  !error "STAGEDIR must be defined"
!endif
!ifndef LICENSEFILE
  !error "LICENSEFILE must be defined"
!endif
!ifndef OUTFILE
  !error "OUTFILE must be defined"
!endif
!ifndef PUBLISHER
  !define PUBLISHER "Zynx-Projects"
!endif
!ifndef HOMEPAGE
  !define HOMEPAGE "https://github.com/Zynx-Projects/Zynx"
!endif

!ifdef SIGN_CMD
  !finalize '${SIGN_CMD} "%1"'
  !uninstfinalize '${SIGN_CMD} "%1"'
!endif

!define APP_NAME "Zynx"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Zynx"

Name "${APP_NAME} ${VERSION}"
OutFile "${OUTFILE}"
BrandingText "${APP_NAME} ${VERSION} (${PUBLISHER})"

VIProductVersion "${VIPRODUCTVERSION}"
VIFileVersion "${VIPRODUCTVERSION}"
VIAddVersionKey "ProductName" "${APP_NAME} Toolchain"
VIAddVersionKey "CompanyName" "${PUBLISHER}"
VIAddVersionKey "FileDescription" "${APP_NAME} Native Compiler Toolchain Installer"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "Copyright (c) 2026 Zynx-Projects, CreationWong, and contributors"

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "nsDialogs.nsh"
!include "x64.nsh"

; Variables
Var InstallMode
Var IsAdmin
Var HasCustomDir
Var ModeDialog
Var RadioCurrentUser
Var RadioAllUsers
Var AddToPath
Var SetStdDir
Var EnvScope
Var EnvScriptPath
Var BinDirArg
Var StdDirArg
Var PrevAllUsersDir
Var PrevCurrentUserDir
Var CliParams
Var CliOptVal
Var IsElevatedFlag
Var UninstMode

; MUI settings
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_NOAUTOCLOSE
!define MUI_UNFINISHPAGE_NOAUTOCLOSE

; Pages
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "${LICENSEFILE}"
Page custom InstallModePageCreate InstallModePageLeave
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_UNPAGE_FINISH

; Languages (English & Simplified Chinese)
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "SimpChinese"

; Localized strings
LangString ModePageTitle ${LANG_ENGLISH} "Choose Installation Scope"
LangString ModePageTitle ${LANG_SIMPCHINESE} "选择安装范围"
LangString ModePageSubTitle ${LANG_ENGLISH} "Install for the current user (no UAC prompt) or for all users."
LangString ModePageSubTitle ${LANG_SIMPCHINESE} "仅为当前用户安装（无需管理员权限），或为所有用户安装。"
LangString ModeIntro ${LANG_ENGLISH} "Select whether to install ${APP_NAME} ${VERSION} for your user account only or for all users on this computer:"
LangString ModeIntro ${LANG_SIMPCHINESE} "请选择仅为您当前账户安装 ${APP_NAME} ${VERSION}，还是为这台计算机的所有用户安装："
LangString ModeCurrentUser ${LANG_ENGLISH} "Install for me only (Current User — recommended, no UAC prompt)"
LangString ModeCurrentUser ${LANG_SIMPCHINESE} "仅为我安装（当前用户——推荐，无需 UAC 提权）"
LangString ModeAllUsers ${LANG_ENGLISH} "Install for all users (Machine-wide — requires administrator privileges)"
LangString ModeAllUsers ${LANG_SIMPCHINESE} "为所有用户安装（系统级——需要管理员权限）"
LangString ModeAdminFailed ${LANG_ENGLISH} "Administrator privileges are required for an all-users installation."
LangString ModeAdminFailed ${LANG_SIMPCHINESE} "为所有用户安装需要管理员权限。"
LangString ModeUninstAdminFailed ${LANG_ENGLISH} "Administrator privileges are required to uninstall the all-users installation."
LangString ModeUninstAdminFailed ${LANG_SIMPCHINESE} "卸载系统级安装需要管理员权限。"
LangString ErrNotX64 ${LANG_ENGLISH} "${APP_NAME} requires 64-bit Windows (x64)."
LangString ErrNotX64 ${LANG_SIMPCHINESE} "${APP_NAME} 仅支持 64 位 Windows（x64）。"
LangString ErrEnvUpdate ${LANG_ENGLISH} "Warning: failed to update environment variables. You may add $\"$INSTDIR\bin$\" to PATH manually."
LangString ErrEnvUpdate ${LANG_SIMPCHINESE} "警告：更新环境变量失败。请手动将 $\"$INSTDIR\bin$\" 添加到 PATH。"

LangString SecCoreName ${LANG_ENGLISH} "Zynx Toolchain & std/ (required)"
LangString SecCoreName ${LANG_SIMPCHINESE} "Zynx 工具链与标准库 std/（必选）"
LangString SecPathName ${LANG_ENGLISH} "Add bin directory to PATH"
LangString SecPathName ${LANG_SIMPCHINESE} "将 bin 目录添加到 PATH"
LangString SecStdDirName ${LANG_ENGLISH} "Set ZYNX_STD_DIR (recommended for cmd.exe)"
LangString SecStdDirName ${LANG_SIMPCHINESE} "设置 ZYNX_STD_DIR（推荐，兼容 cmd.exe 裸命令）"

LangString SecCoreDesc ${LANG_ENGLISH} "Installs zynxc, zxtest, zxfmt, zxdoc, zxdb, zxprof, zxpkg, std/, docs, and MIT/Apache-2.0 licenses."
LangString SecCoreDesc ${LANG_SIMPCHINESE} "安装 zynxc、zxtest、zxfmt、zxdoc、zxdb、zxprof、zxpkg、std/ 标准库、文档及双许可文件。"
LangString SecPathDesc ${LANG_ENGLISH} "Safely appends $INSTDIR\bin to PATH without truncating long PATH values or expanding %SystemRoot%."
LangString SecPathDesc ${LANG_SIMPCHINESE} "安全追加 $INSTDIR\bin 到 PATH（不截断超长 PATH，保留 %SystemRoot% 等未展开变量）。"
LangString SecStdDirDesc ${LANG_ENGLISH} "Sets ZYNX_STD_DIR to $INSTDIR\std so bare 'zynxc' works in cmd.exe. Note: explicit --std-dir still takes precedence; dev checkouts should pass --std-dir std. Planned to be retired automatically in 0.3.0."
LangString SecStdDirDesc ${LANG_SIMPCHINESE} "将 ZYNX_STD_DIR 设为 $INSTDIR\std，使 cmd.exe 裸命令 zynxc 可直接定位标准库。注：源码树便携开发版请传 --std-dir std；计划在 0.3.0 解析真实可执行路径后自动清理。"

!macro DefineStripTrailingSlash fnName
Function ${fnName}
  Exch $R1
  Push $R2
  Push $R3
  ${Do}
    StrLen $R2 $R1
    ${If} $R2 <= 3
      ${ExitDo}
    ${EndIf}
    IntOp $R2 $R2 - 1
    StrCpy $R3 $R1 1 $R2
    ${If} $R3 != "\"
      ${ExitDo}
    ${EndIf}
    StrCpy $R1 $R1 $R2
  ${Loop}
  Pop $R3
  Pop $R2
  Exch $R1
FunctionEnd
!macroend
!insertmacro DefineStripTrailingSlash "StripTrailingSlash"
!insertmacro DefineStripTrailingSlash "un.StripTrailingSlash"

Function SetDefaultInstDir
  ${If} $HasCustomDir == "1"
    Return
  ${EndIf}
  ${If} $InstallMode == "AllUsers"
    ${If} $PrevAllUsersDir != ""
      StrCpy $INSTDIR $PrevAllUsersDir
    ${Else}
      StrCpy $INSTDIR "$PROGRAMFILES64\${APP_NAME}"
    ${EndIf}
  ${Else}
    ${If} $PrevCurrentUserDir != ""
      StrCpy $INSTDIR $PrevCurrentUserDir
    ${Else}
      ReadEnvStr $0 "LOCALAPPDATA"
      ${If} $0 != ""
        StrCpy $INSTDIR "$0\Programs\${APP_NAME}"
      ${Else}
        StrCpy $INSTDIR "$LOCALAPPDATA\Programs\${APP_NAME}"
      ${EndIf}
    ${EndIf}
  ${EndIf}
FunctionEnd

Function ApplyInstallContext
  ${If} $InstallMode == "AllUsers"
    SetShellVarContext all
    StrCpy $EnvScope "Machine"
  ${Else}
    SetShellVarContext current
    StrCpy $EnvScope "User"
  ${EndIf}
  Call SetDefaultInstDir
FunctionEnd

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_OK|MB_ICONSTOP "$(ErrNotX64)"
    Abort
  ${EndIf}
  SetRegView 64

  StrCpy $HasCustomDir "0"
  ${If} $INSTDIR != ""
    Push $INSTDIR
    Call StripTrailingSlash
    Pop $INSTDIR
    StrCpy $HasCustomDir "1"
  ${EndIf}

  UserInfo::GetAccountType
  Pop $0
  ${If} $0 == "Admin"
    StrCpy $IsAdmin "1"
  ${Else}
    StrCpy $IsAdmin "0"
  ${EndIf}

  ReadRegStr $PrevAllUsersDir HKLM "${UNINSTALL_KEY}" "InstallLocation"
  ReadRegStr $PrevCurrentUserDir HKCU "${UNINSTALL_KEY}" "InstallLocation"

  StrCpy $AddToPath "0"
  StrCpy $SetStdDir "0"
  StrCpy $InstallMode "CurrentUser"
  StrCpy $IsElevatedFlag "0"
  ${GetParameters} $CliParams

  ClearErrors
  ${GetOptions} $CliParams "/ELEVATED" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $IsElevatedFlag "1"
  ${EndIf}

  ${If} $IsAdmin == "1"
  ${AndIf} $PrevAllUsersDir != ""
    StrCpy $InstallMode "AllUsers"
  ${EndIf}

  ClearErrors
  ${GetOptions} $CliParams "/CurrentUser" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $InstallMode "CurrentUser"
  ${EndIf}

  ClearErrors
  ${GetOptions} $CliParams "/AllUsers" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $InstallMode "AllUsers"
    ${If} $IsAdmin != "1"
      ${If} ${Silent}
        SetErrorLevel 740
        Quit
      ${EndIf}
      ${If} $IsElevatedFlag == "1"
        MessageBox MB_OK|MB_ICONSTOP "$(ModeAdminFailed)"
        Abort
      ${EndIf}
      StrCpy $R0 "/AllUsers /ELEVATED"
      ${If} $HasCustomDir == "1"
        StrCpy $R0 "$R0 /D=$INSTDIR"
      ${EndIf}
      ClearErrors
      ExecShell "runas" "$EXEPATH" $R0
      ${If} ${Errors}
        MessageBox MB_OK|MB_ICONEXCLAMATION "$(ModeAdminFailed)"
        Abort
      ${EndIf}
      SetErrorLevel 0
      Quit
    ${EndIf}
  ${EndIf}

  Call ApplyInstallContext
FunctionEnd

Function InstallModePageCreate
  !insertmacro MUI_HEADER_TEXT "$(ModePageTitle)" "$(ModePageSubTitle)"
  nsDialogs::Create 1018
  Pop $ModeDialog
  ${If} $ModeDialog == error
    Abort
  ${EndIf}

  ${NSD_CreateLabel} 0 0 100% 24u "$(ModeIntro)"
  Pop $0

  ${NSD_CreateRadioButton} 8u 32u 95% 18u "$(ModeCurrentUser)"
  Pop $RadioCurrentUser

  ${NSD_CreateRadioButton} 8u 56u 95% 18u "$(ModeAllUsers)"
  Pop $RadioAllUsers

  ${If} $InstallMode == "AllUsers"
    ${NSD_Check} $RadioAllUsers
  ${Else}
    ${NSD_Check} $RadioCurrentUser
  ${EndIf}

  nsDialogs::Show
FunctionEnd

Function InstallModePageLeave
  ${NSD_GetState} $RadioAllUsers $0
  ${If} $0 == ${BST_CHECKED}
    StrCpy $InstallMode "AllUsers"
    ${If} $IsAdmin != "1"
      ${If} $IsElevatedFlag == "1"
        MessageBox MB_OK|MB_ICONSTOP "$(ModeAdminFailed)"
        Abort
      ${EndIf}
      StrCpy $R0 "/AllUsers /ELEVATED"
      ${If} $HasCustomDir == "1"
        StrCpy $R0 "$R0 /D=$INSTDIR"
      ${EndIf}
      ClearErrors
      ExecShell "runas" "$EXEPATH" $R0
      ${If} ${Errors}
        MessageBox MB_OK|MB_ICONEXCLAMATION "$(ModeAdminFailed)"
        Abort
      ${EndIf}
      SetErrorLevel 0
      Quit
    ${EndIf}
  ${Else}
    StrCpy $InstallMode "CurrentUser"
  ${EndIf}
  Call ApplyInstallContext
FunctionEnd

Section "$(SecCoreName)" SecCore
  SectionIn RO
  SetRegView 64

  SetOutPath "$INSTDIR\bin"
  File "${STAGEDIR}\bin\zynxc.exe"
  File "${STAGEDIR}\bin\zxtest.exe"
  File "${STAGEDIR}\bin\zxfmt.exe"
  File "${STAGEDIR}\bin\zxdoc.exe"
  File "${STAGEDIR}\bin\zxdb.exe"
  File "${STAGEDIR}\bin\zxprof.exe"
  File "${STAGEDIR}\bin\zxpkg.exe"

  SetOutPath "$INSTDIR\std"
  File "${STAGEDIR}\std\*"

  SetOutPath "$INSTDIR"
  File "${STAGEDIR}\bootstrap.lock"
  File "${STAGEDIR}\README.md"
  File "${STAGEDIR}\README.en.md"
  File "${STAGEDIR}\LICENSE"
  File "${STAGEDIR}\LICENSE-MIT"
  File "${STAGEDIR}\LICENSE-APACHE"

  WriteUninstaller "$INSTDIR\uninstall.exe"

  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2

  ${If} $InstallMode == "AllUsers"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "DisplayName" "${APP_NAME} ${VERSION}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "Publisher" "${PUBLISHER}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "URLInfoAbout" "${HOMEPAGE}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\bin\zynxc.exe"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "UninstallString" "$\"$INSTDIR\uninstall.exe$\""
    WriteRegStr HKLM "${UNINSTALL_KEY}" "QuietUninstallString" "$\"$INSTDIR\uninstall.exe$\" /S"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "InstallMode" "AllUsers"
    WriteRegDWORD HKLM "${UNINSTALL_KEY}" "NoModify" 1
    WriteRegDWORD HKLM "${UNINSTALL_KEY}" "NoRepair" 1
    WriteRegDWORD HKLM "${UNINSTALL_KEY}" "EstimatedSize" "$0"
  ${Else}
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "${APP_NAME} ${VERSION}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "Publisher" "${PUBLISHER}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "URLInfoAbout" "${HOMEPAGE}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\bin\zynxc.exe"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" "$\"$INSTDIR\uninstall.exe$\""
    WriteRegStr HKCU "${UNINSTALL_KEY}" "QuietUninstallString" "$\"$INSTDIR\uninstall.exe$\" /S"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallMode" "CurrentUser"
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "EstimatedSize" "$0"
  ${EndIf}

  ; Save helper script for uninstaller use as well
  SetOutPath "$INSTDIR"
  File "${STAGEDIR}\update_env.ps1"
SectionEnd

Section "$(SecPathName)" SecPath
  StrCpy $AddToPath "1"
SectionEnd

Section "$(SecStdDirName)" SecStdDir
  StrCpy $SetStdDir "1"
SectionEnd

Section "-ApplyEnvironment"
  ; Note for 0.3.0 (Option B): when real executable-path lookup lands in zynxc,
  ; remove any legacy ZYNX_STD_DIR equal to "$INSTDIR\std" during upgrade.
  ${If} $AddToPath == "1"
  ${OrIf} $SetStdDir == "1"
    StrCpy $EnvScriptPath "$INSTDIR\update_env.ps1"
    StrCpy $BinDirArg ""
    StrCpy $StdDirArg ""
    ${If} $AddToPath == "1"
      StrCpy $BinDirArg '-BinDir "$INSTDIR\bin"'
    ${EndIf}
    ${If} $SetStdDir == "1"
      StrCpy $StdDirArg '-StdDir "$INSTDIR\std"'
    ${EndIf}
    nsExec::ExecToStack 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$EnvScriptPath" -Action add -Scope $EnvScope $BinDirArg $StdDirArg'
    Pop $0
    Pop $1
    ${If} $0 != "0"
      DetailPrint "update_env.ps1 failed ($0): $1"
      ${IfNot} ${Silent}
        MessageBox MB_OK|MB_ICONEXCLAMATION "$(ErrEnvUpdate)"
      ${EndIf}
    ${EndIf}
  ${EndIf}
  ${If} $InstallMode == "AllUsers"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "ManagedPath" "$AddToPath"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "ManagedStdDir" "$SetStdDir"
  ${Else}
    WriteRegStr HKCU "${UNINSTALL_KEY}" "ManagedPath" "$AddToPath"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "ManagedStdDir" "$SetStdDir"
  ${EndIf}
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecCore} $(SecCoreDesc)
  !insertmacro MUI_DESCRIPTION_TEXT ${SecPath} $(SecPathDesc)
  !insertmacro MUI_DESCRIPTION_TEXT ${SecStdDir} $(SecStdDirDesc)
!insertmacro MUI_FUNCTION_DESCRIPTION_END

; Uninstaller
Function un.onInit
  SetRegView 64
  UserInfo::GetAccountType
  Pop $0
  ${If} $0 == "Admin"
    StrCpy $IsAdmin "1"
  ${Else}
    StrCpy $IsAdmin "0"
  ${EndIf}

  ${GetParameters} $CliParams
  StrCpy $IsElevatedFlag "0"
  ClearErrors
  ${GetOptions} $CliParams "/ELEVATED" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $IsElevatedFlag "1"
  ${EndIf}

  StrCpy $UninstMode "CurrentUser"
  ReadRegStr $0 HKLM "${UNINSTALL_KEY}" "InstallLocation"
  ReadRegStr $1 HKCU "${UNINSTALL_KEY}" "InstallLocation"
  Push $0
  Call un.StripTrailingSlash
  Pop $0
  Push $1
  Call un.StripTrailingSlash
  Pop $1
  Push $EXEDIR
  Call un.StripTrailingSlash
  Pop $2

  ${If} $0 != ""
  ${AndIf} $0 == $2
    StrCpy $UninstMode "AllUsers"
  ${ElseIf} $1 != ""
  ${AndIf} $1 == $2
    StrCpy $UninstMode "CurrentUser"
  ${EndIf}

  ${If} $UninstMode == "AllUsers"
    SetShellVarContext all
    StrCpy $EnvScope "Machine"
    ${If} $IsAdmin != "1"
      ${If} ${Silent}
        SetErrorLevel 740
        Quit
      ${EndIf}
      ${If} $IsElevatedFlag == "1"
        MessageBox MB_OK|MB_ICONSTOP "$(ModeUninstAdminFailed)"
        Abort
      ${EndIf}
      ClearErrors
      ExecShell "runas" "$EXEPATH" "/ELEVATED"
      ${If} ${Errors}
        MessageBox MB_OK|MB_ICONEXCLAMATION "$(ModeUninstAdminFailed)"
        Abort
      ${EndIf}
      SetErrorLevel 0
      Quit
    ${EndIf}
  ${Else}
    SetShellVarContext current
    StrCpy $EnvScope "User"
  ${EndIf}
FunctionEnd

Section "Uninstall"
  SetRegView 64

  ${If} $UninstMode == "AllUsers"
    ReadRegStr $2 HKLM "${UNINSTALL_KEY}" "ManagedPath"
    ReadRegStr $3 HKLM "${UNINSTALL_KEY}" "ManagedStdDir"
  ${Else}
    ReadRegStr $2 HKCU "${UNINSTALL_KEY}" "ManagedPath"
    ReadRegStr $3 HKCU "${UNINSTALL_KEY}" "ManagedStdDir"
  ${EndIf}

  ${If} $2 == ""
    StrCpy $2 "1"
  ${EndIf}
  ${If} $3 == ""
    StrCpy $3 "1"
  ${EndIf}

  ${If} $2 == "1"
  ${OrIf} $3 == "1"
    IfFileExists "$INSTDIR\update_env.ps1" 0 skip_env_cleanup
      StrCpy $BinDirArg ""
      StrCpy $StdDirArg ""
      ${If} $2 == "1"
        StrCpy $BinDirArg '-BinDir "$INSTDIR\bin"'
      ${EndIf}
      ${If} $3 == "1"
        StrCpy $StdDirArg '-StdDir "$INSTDIR\std"'
      ${EndIf}
      nsExec::ExecToStack 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$INSTDIR\update_env.ps1" -Action remove -Scope $EnvScope $BinDirArg $StdDirArg'
      Pop $0
      Pop $1
      ${If} $0 != "0"
        DetailPrint "update_env.ps1 remove failed ($0): $1"
      ${EndIf}
    skip_env_cleanup:
  ${EndIf}

  Delete "$INSTDIR\bin\zynxc.exe"
  Delete "$INSTDIR\bin\zxtest.exe"
  Delete "$INSTDIR\bin\zxfmt.exe"
  Delete "$INSTDIR\bin\zxdoc.exe"
  Delete "$INSTDIR\bin\zxdb.exe"
  Delete "$INSTDIR\bin\zxprof.exe"
  Delete "$INSTDIR\bin\zxpkg.exe"
  RMDir "$INSTDIR\bin"

  Delete "$INSTDIR\std\*"
  RMDir "$INSTDIR\std"

  Delete "$INSTDIR\bootstrap.lock"
  Delete "$INSTDIR\README.md"
  Delete "$INSTDIR\README.en.md"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\LICENSE-MIT"
  Delete "$INSTDIR\LICENSE-APACHE"
  Delete "$INSTDIR\update_env.ps1"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"

  ${If} $UninstMode == "AllUsers"
    DeleteRegKey HKLM "${UNINSTALL_KEY}"
  ${Else}
    DeleteRegKey HKCU "${UNINSTALL_KEY}"
  ${EndIf}
SectionEnd
