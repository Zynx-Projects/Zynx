; SPDX-License-Identifier: MIT OR Apache-2.0
; Zynx Windows x64 NSIS Installer (stock NSIS 3.x, zero third-party plugins)
; Uses RequestExecutionLevel user (asInvoker) with seamless runas relaunch for AllUsers.

Unicode true
ManifestDPIAware true
SetCompressor /SOLID lzma
RequestExecutionLevel user

!ifndef VERSION
  !error "VERSION must be defined (e.g. /DVERSION=0.6.0)"
!endif
!ifndef VERSION_MAJOR
  !define VERSION_MAJOR 0
!endif
!ifndef VERSION_MINOR
  !define VERSION_MINOR 6
!endif
!ifndef INSTALL_DATE
  !define INSTALL_DATE "20261227"
!endif
!ifndef VIPRODUCTVERSION
  !error "VIPRODUCTVERSION must be defined (e.g. /DVIPRODUCTVERSION=0.6.0.0)"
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
!include "WordFunc.nsh"
!include "Sections.nsh"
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
Var CreateShortcuts
Var CliPathMode
Var CliStdDirMode
Var CliShortcutsMode
Var EnvScope
Var EnvScriptPath
Var BinDirArg
Var StdDirArg
Var OldBinArg
Var OldStdArg
Var PrevAllUsersDir
Var PrevCurrentUserDir
Var PrevDir
Var PrevVersion
Var PrevManagedPath
Var PrevManagedStdDir
Var InstallKind
Var StatusText
Var CliParams
Var CliOptVal
Var IsElevatedFlag
Var SkipIntroFlag
Var UninstMode
Var EnvExitCode
Var EnvOut

; MUI settings
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_NOAUTOCLOSE
!define MUI_UNFINISHPAGE_NOAUTOCLOSE
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_NOTCHECKED
!define MUI_FINISHPAGE_RUN_TEXT "$(FinishRunDevPrompt)"
!define MUI_FINISHPAGE_RUN_FUNCTION LaunchDevPrompt

; Pages
!define MUI_PAGE_CUSTOMFUNCTION_PRE SkipIntroPre
!insertmacro MUI_PAGE_WELCOME
!define MUI_PAGE_CUSTOMFUNCTION_PRE SkipIntroPre
!insertmacro MUI_PAGE_LICENSE "${LICENSEFILE}"
Page custom InstallModePageCreate InstallModePageLeave
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE DirectoryPageLeave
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
LangString ModeStatusFresh ${LANG_ENGLISH} "Installation type: Fresh install (${VERSION})."
LangString ModeStatusFresh ${LANG_SIMPCHINESE} "安装类型：全新安装（${VERSION}）。"
LangString ModeStatusUpgrade ${LANG_ENGLISH} "Installation type: Upgrade from $PrevVersion to ${VERSION}."
LangString ModeStatusUpgrade ${LANG_SIMPCHINESE} "安装类型：从 $PrevVersion 升级至 ${VERSION}。"
LangString ModeStatusReinstall ${LANG_ENGLISH} "Installation type: Reinstall / repair (${VERSION})."
LangString ModeStatusReinstall ${LANG_SIMPCHINESE} "安装类型：同版本重新安装 / 修复（${VERSION}）。"
LangString ModeStatusDowngrade ${LANG_ENGLISH} "Installation type: Downgrade from $PrevVersion to ${VERSION}."
LangString ModeStatusDowngrade ${LANG_SIMPCHINESE} "安装类型：从 $PrevVersion 降级至 ${VERSION}。"
LangString ModeDowngradeConfirm ${LANG_ENGLISH} "${APP_NAME} $PrevVersion is already installed. Do you want to downgrade to ${VERSION}?"
LangString ModeDowngradeConfirm ${LANG_SIMPCHINESE} "检测到已安装更高版本 ${APP_NAME} $PrevVersion，确定要降级到 ${VERSION} 吗？"
LangString ModeAdminFailed ${LANG_ENGLISH} "Administrator privileges are required for an all-users installation."
LangString ModeAdminFailed ${LANG_SIMPCHINESE} "为所有用户安装需要管理员权限。"
LangString ModeUninstAdminFailed ${LANG_ENGLISH} "Administrator privileges are required to uninstall the all-users installation."
LangString ModeUninstAdminFailed ${LANG_SIMPCHINESE} "卸载系统级安装需要管理员权限。"
LangString ErrNotX64 ${LANG_ENGLISH} "${APP_NAME} requires 64-bit Windows (x64)."
LangString ErrNotX64 ${LANG_SIMPCHINESE} "${APP_NAME} 仅支持 64 位 Windows（x64）。"
LangString WarnNonEmptyDir ${LANG_ENGLISH} "The selected folder is not empty and does not look like an existing ${APP_NAME} installation:$\r$\n$\"$INSTDIR$\"$\r$\n$\r$\nDo you want to install ${APP_NAME} directly into this folder anyway?"
LangString WarnNonEmptyDir ${LANG_SIMPCHINESE} "所选目录非空且未检测到已有 ${APP_NAME} 安装：$\r$\n$\"$INSTDIR$\"$\r$\n$\r$\n确定仍要直接安装到此目录吗？"
LangString ErrFileInUse ${LANG_ENGLISH} "A ${APP_NAME} binary appears to be in use:$\r$\n$R0$\r$\n$\r$\nPlease close running ${APP_NAME} processes and click Retry."
LangString ErrFileInUse ${LANG_SIMPCHINESE} "以下 ${APP_NAME} 可执行文件正在被占用：$\r$\n$R0$\r$\n$\r$\n请关闭正在运行的 ${APP_NAME} 进程后点击“重试”。"
LangString ErrEnvUpdate ${LANG_ENGLISH} "Warning: failed to update environment variables. You may add $\"$INSTDIR\bin$\" to PATH manually."
LangString ErrEnvUpdate ${LANG_SIMPCHINESE} "警告：更新环境变量失败。请手动将 $\"$INSTDIR\bin$\" 添加到 PATH。"
LangString FinishRunDevPrompt ${LANG_ENGLISH} "Open Zynx Developer Prompt"
LangString FinishRunDevPrompt ${LANG_SIMPCHINESE} "打开 Zynx 开发者命令行"

LangString SecCoreName ${LANG_ENGLISH} "Zynx Toolchain, std/ & docs/ (required)"
LangString SecCoreName ${LANG_SIMPCHINESE} "Zynx 工具链、标准库 std/ 与文档 docs/（必选）"
LangString SecPathName ${LANG_ENGLISH} "Add bin directory to PATH"
LangString SecPathName ${LANG_SIMPCHINESE} "将 bin 目录添加到 PATH"
LangString SecStdDirName ${LANG_ENGLISH} "Set ZYNX_STD_DIR (optional legacy compatibility)"
LangString SecStdDirName ${LANG_SIMPCHINESE} "设置 ZYNX_STD_DIR（可选，仅兼容旧脚本）"
LangString SecShortcutsName ${LANG_ENGLISH} "Create Start Menu shortcuts"
LangString SecShortcutsName ${LANG_SIMPCHINESE} "创建开始菜单快捷方式"

LangString SecCoreDesc ${LANG_ENGLISH} "Installs all 7 tools (zynxc, zxtest, zxfmt, zxdoc, zxdb, zxprof, zxpkg), std/ (38 modules in 10 categories), web/, docs/*.md, CHANGELOG.md, READMEs, and MIT/Apache-2.0 licenses."
LangString SecCoreDesc ${LANG_SIMPCHINESE} "安装全部 7 个工具（zynxc、zxtest、zxfmt、zxdoc、zxdb、zxprof、zxpkg）、std/（10 大类 38 个模块）、web/、docs/*.md、CHANGELOG.md、README 与 MIT/Apache-2.0 双许可。"
LangString SecPathDesc ${LANG_ENGLISH} "Safely appends $INSTDIR\bin to PATH without truncating long PATH values or expanding %SystemRoot%."
LangString SecPathDesc ${LANG_SIMPCHINESE} "安全追加 $INSTDIR\bin 到 PATH（不截断超长 PATH，保留 %SystemRoot% 等未展开变量）。"
LangString SecStdDirDesc ${LANG_ENGLISH} "Not required: zynxc automatically locates $INSTDIR\std relative to its own binary. Enable only if older external scripts require an explicit ZYNX_STD_DIR (may affect side-by-side dev trees)."
LangString SecStdDirDesc ${LANG_SIMPCHINESE} "通常无需勾选：zynxc 已自动从可执行文件相对路径定位 $INSTDIR\std。仅在旧外部脚本依赖 ZYNX_STD_DIR 时启用（可能影响并行开发树）。"
LangString SecShortcutsDesc ${LANG_ENGLISH} "Adds Start Menu entries for Zynx Developer Prompt, README, docs/, and Uninstall Zynx."
LangString SecShortcutsDesc ${LANG_SIMPCHINESE} "在开始菜单创建 Zynx 开发者命令行、README、docs/ 文档与卸载入口。"

; Helpers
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

; Splits SemVer string into (core, prerelease) ignoring +build metadata.
Function SplitSemVer
  Exch $R0 ; input
  Push $R1 ; len
  Push $R2 ; idx
  Push $R3 ; char
  Push $R4 ; core
  Push $R5 ; pre
  StrLen $R1 $R0
  StrCpy $R4 $R0
  StrCpy $R5 ""
  StrCpy $R2 0
  ${While} $R2 < $R1
    StrCpy $R3 $R0 1 $R2
    ${If} $R3 == "+"
      StrCpy $R4 $R0 $R2
      ${ExitWhile}
    ${EndIf}
    ${If} $R3 == "-"
      StrCpy $R4 $R0 $R2
      IntOp $R2 $R2 + 1
      StrCpy $R5 $R0 "" $R2
      ; strip optional +build from prerelease
      StrLen $R1 $R5
      StrCpy $R2 0
      ${While} $R2 < $R1
        StrCpy $R3 $R5 1 $R2
        ${If} $R3 == "+"
          StrCpy $R5 $R5 $R2
          ${ExitWhile}
        ${EndIf}
        IntOp $R2 $R2 + 1
      ${EndWhile}
      ${ExitWhile}
    ${EndIf}
    IntOp $R2 $R2 + 1
  ${EndWhile}
  StrCpy $R0 $R4
  StrCpy $R1 $R5
  Pop $R5
  Pop $R4
  Pop $R3
  Pop $R2
  Exch $R1 ; top=pre
  Exch
  Exch $R0 ; next=core
  Exch
FunctionEnd

; Compares $PrevVersion vs ${VERSION} and sets $InstallKind = fresh|upgrade|reinstall|downgrade
Function RefreshInstallKind
  ${If} $InstallMode == "AllUsers"
    ReadRegStr $PrevDir HKLM "${UNINSTALL_KEY}" "InstallLocation"
    ReadRegStr $PrevVersion HKLM "${UNINSTALL_KEY}" "DisplayVersion"
    ReadRegStr $PrevManagedPath HKLM "${UNINSTALL_KEY}" "ManagedPath"
    ReadRegStr $PrevManagedStdDir HKLM "${UNINSTALL_KEY}" "ManagedStdDir"
  ${Else}
    ReadRegStr $PrevDir HKCU "${UNINSTALL_KEY}" "InstallLocation"
    ReadRegStr $PrevVersion HKCU "${UNINSTALL_KEY}" "DisplayVersion"
    ReadRegStr $PrevManagedPath HKCU "${UNINSTALL_KEY}" "ManagedPath"
    ReadRegStr $PrevManagedStdDir HKCU "${UNINSTALL_KEY}" "ManagedStdDir"
  ${EndIf}

  ${If} $PrevDir != ""
    Push $PrevDir
    Call StripTrailingSlash
    Pop $PrevDir
  ${EndIf}

  ${If} $PrevVersion == ""
    StrCpy $InstallKind "fresh"
    StrCpy $StatusText "$(ModeStatusFresh)"
    Return
  ${EndIf}

  Push $PrevVersion
  Call SplitSemVer
  Pop $R1 ; prev pre
  Pop $R0 ; prev core

  Push "${VERSION}"
  Call SplitSemVer
  Pop $R3 ; cur pre
  Pop $R2 ; cur core

  ${VersionCompare} "$R0" "$R2" $R4
  ${If} $R4 == 2
    StrCpy $InstallKind "upgrade"
  ${ElseIf} $R4 == 1
    StrCpy $InstallKind "downgrade"
  ${Else}
    ${If} $R1 == ""
    ${AndIf} $R3 != ""
      StrCpy $InstallKind "downgrade"
    ${ElseIf} $R1 != ""
    ${AndIf} $R3 == ""
      StrCpy $InstallKind "upgrade"
    ${ElseIf} $R1 == $R3
      StrCpy $InstallKind "reinstall"
    ${Else}
      ${VersionCompare} "$R1" "$R3" $R5
      ${If} $R5 == 2
        StrCpy $InstallKind "upgrade"
      ${ElseIf} $R5 == 1
        StrCpy $InstallKind "downgrade"
      ${Else}
        StrCpy $InstallKind "reinstall"
      ${EndIf}
    ${EndIf}
  ${EndIf}

  ${If} $InstallKind == "upgrade"
    StrCpy $StatusText "$(ModeStatusUpgrade)"
  ${ElseIf} $InstallKind == "downgrade"
    StrCpy $StatusText "$(ModeStatusDowngrade)"
  ${Else}
    StrCpy $StatusText "$(ModeStatusReinstall)"
  ${EndIf}
FunctionEnd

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
  Call RefreshInstallKind
FunctionEnd

Function CheckFileInUse
  Exch $R0 ; file path
  Push $R1
  IfFileExists "$R0" 0 done_ok
  retry_loop:
    ClearErrors
    FileOpen $R1 "$R0" a
    IfErrors 0 unlocked
    ${If} ${Silent}
      Pop $R1
      SetErrorLevel 32
      Abort "File in use: $R0"
    ${EndIf}
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "$(ErrFileInUse)" IDRETRY retry_loop
    Pop $R1
    Abort
  unlocked:
    FileClose $R1
  done_ok:
  Pop $R1
  Pop $R0
FunctionEnd

Function SkipIntroPre
  ${If} $SkipIntroFlag == "1"
    Abort
  ${EndIf}
FunctionEnd

Function RelaunchAllUsers
  ${If} $IsElevatedFlag == "1"
    MessageBox MB_OK|MB_ICONSTOP "$(ModeAdminFailed)"
    Abort
  ${EndIf}
  StrCpy $R0 "/AllUsers /ELEVATED /SKIPINTRO"
  ${If} $CliPathMode == "1"
    StrCpy $R0 "$R0 /PATH"
  ${ElseIf} $CliPathMode == "0"
    StrCpy $R0 "$R0 /NOPATH"
  ${EndIf}
  ${If} $CliStdDirMode == "1"
    StrCpy $R0 "$R0 /STDDIR"
  ${ElseIf} $CliStdDirMode == "0"
    StrCpy $R0 "$R0 /NOSTDDIR"
  ${EndIf}
  ${If} $CliShortcutsMode == "1"
    StrCpy $R0 "$R0 /SHORTCUTS"
  ${ElseIf} $CliShortcutsMode == "0"
    StrCpy $R0 "$R0 /NOSHORTCUTS"
  ${EndIf}
  ${If} $HasCustomDir == "1"
    ; NSIS requires /D= to be the last parameter and unquoted.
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
  StrCpy $CreateShortcuts "0"
  StrCpy $CliPathMode ""
  StrCpy $CliStdDirMode ""
  StrCpy $CliShortcutsMode ""
  StrCpy $InstallMode "CurrentUser"
  StrCpy $IsElevatedFlag "0"
  StrCpy $SkipIntroFlag "0"
  ${GetParameters} $CliParams

  ClearErrors
  ${GetOptions} $CliParams "/ELEVATED" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $IsElevatedFlag "1"
  ${EndIf}

  ClearErrors
  ${GetOptions} $CliParams "/SKIPINTRO" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $SkipIntroFlag "1"
  ${EndIf}

  ClearErrors
  ${GetOptions} $CliParams "/PATH" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $CliPathMode "1"
  ${EndIf}
  ClearErrors
  ${GetOptions} $CliParams "/NOPATH" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $CliPathMode "0"
  ${EndIf}

  ClearErrors
  ${GetOptions} $CliParams "/STDDIR" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $CliStdDirMode "1"
  ${EndIf}
  ClearErrors
  ${GetOptions} $CliParams "/NOSTDDIR" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $CliStdDirMode "0"
  ${EndIf}

  ClearErrors
  ${GetOptions} $CliParams "/SHORTCUTS" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $CliShortcutsMode "1"
  ${EndIf}
  ClearErrors
  ${GetOptions} $CliParams "/NOSHORTCUTS" $CliOptVal
  ${IfNot} ${Errors}
    StrCpy $CliShortcutsMode "0"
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
      Call RelaunchAllUsers
    ${EndIf}
  ${EndIf}

  Call ApplyInstallContext
  Call ApplyCliSectionOverrides
FunctionEnd

Function .onVerifyInstDir
  Push $INSTDIR
  Call StripTrailingSlash
  Pop $R0
  StrLen $R1 $R0
  ${If} $R1 <= 3
    Abort
  ${EndIf}
  ${If} $R0 == $WINDIR
    Abort
  ${EndIf}
  StrLen $R2 $WINDIR
  IntOp $R2 $R2 + 1
  StrCpy $R3 $R0 $R2
  ${If} $R3 == "$WINDIR\"
    Abort
  ${EndIf}
  ${If} $R0 == $SYSDIR
    Abort
  ${EndIf}
  StrLen $R2 $SYSDIR
  IntOp $R2 $R2 + 1
  StrCpy $R3 $R0 $R2
  ${If} $R3 == "$SYSDIR\"
    Abort
  ${EndIf}
FunctionEnd

Function DirectoryPageLeave
  Push $INSTDIR
  Call StripTrailingSlash
  Pop $INSTDIR

  IfFileExists "$INSTDIR\bin\zynxc.exe" dir_ok 0
  IfFileExists "$INSTDIR\*.*" 0 dir_ok
  FindFirst $0 $1 "$INSTDIR\*.*"
  StrCpy $2 "0"
  ${DoWhile} $1 != ""
    ${If} $1 != "."
    ${AndIf} $1 != ".."
      StrCpy $2 "1"
      ${ExitDo}
    ${EndIf}
    FindNext $0 $1
  ${Loop}
  FindClose $0
  ${If} $2 == "1"
    MessageBox MB_YESNO|MB_ICONEXCLAMATION "$(WarnNonEmptyDir)" IDYES dir_ok
    Abort
  ${EndIf}
  dir_ok:
FunctionEnd

Function InstallModePageCreate
  ${If} $SkipIntroFlag == "1"
    Abort
  ${EndIf}
  !insertmacro MUI_HEADER_TEXT "$(ModePageTitle)" "$(ModePageSubTitle)"
  nsDialogs::Create 1018
  Pop $ModeDialog
  ${If} $ModeDialog == error
    Abort
  ${EndIf}

  ${NSD_CreateLabel} 0 0 100% 14u "$StatusText"
  Pop $0

  ${NSD_CreateLabel} 0 18u 100% 24u "$(ModeIntro)"
  Pop $0

  ${NSD_CreateRadioButton} 8u 46u 95% 18u "$(ModeCurrentUser)"
  Pop $RadioCurrentUser

  ${NSD_CreateRadioButton} 8u 70u 95% 18u "$(ModeAllUsers)"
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
      Call RelaunchAllUsers
    ${EndIf}
  ${Else}
    StrCpy $InstallMode "CurrentUser"
  ${EndIf}
  Call ApplyInstallContext
  ${If} $InstallKind == "downgrade"
  ${AndIfNot} ${Silent}
    MessageBox MB_YESNO|MB_ICONEXCLAMATION "$(ModeDowngradeConfirm)" IDYES +2
    Abort
  ${EndIf}
FunctionEnd

Function LaunchDevPrompt
  Exec '"$SYSDIR\cmd.exe" /k "set PATH=$INSTDIR\bin;%PATH% && zynxc --version && echo Zynx ready in %CD%"'
FunctionEnd

Section "$(SecCoreName)" SecCore
  SectionIn RO
  SetRegView 64

  ; Ensure target binaries are not locked before overwriting
  Push "$INSTDIR\bin\zynxc.exe"
  Call CheckFileInUse
  Push "$INSTDIR\bin\zxtest.exe"
  Call CheckFileInUse
  Push "$INSTDIR\bin\zxfmt.exe"
  Call CheckFileInUse
  Push "$INSTDIR\bin\zxdoc.exe"
  Call CheckFileInUse
  Push "$INSTDIR\bin\zxdb.exe"
  Call CheckFileInUse
  Push "$INSTDIR\bin\zxprof.exe"
  Call CheckFileInUse
  Push "$INSTDIR\bin\zxpkg.exe"
  Call CheckFileInUse

  ; Remove obsolete std/ files and subdirectories (e.g. legacy flat std/*.zx) on upgrade
  IfFileExists "$INSTDIR\std\std.zm" 0 skip_clean_std
    RMDir /r "$INSTDIR\std"
    CreateDirectory "$INSTDIR\std"
  skip_clean_std:

  ; Refresh docs/*.md cleanly on upgrade of an existing Zynx install
  IfFileExists "$INSTDIR\bin\zynxc.exe" 0 skip_clean_docs
    Delete "$INSTDIR\docs\*.md"
  skip_clean_docs:

  SetOutPath "$INSTDIR\bin"
  File "${STAGEDIR}\bin\zynxc.exe"
  File "${STAGEDIR}\bin\zxtest.exe"
  File "${STAGEDIR}\bin\zxfmt.exe"
  File "${STAGEDIR}\bin\zxdoc.exe"
  File "${STAGEDIR}\bin\zxdb.exe"
  File "${STAGEDIR}\bin\zxprof.exe"
  File "${STAGEDIR}\bin\zxpkg.exe"

  SetOutPath "$INSTDIR\std"
  File /r "${STAGEDIR}\std\*"

  SetOutPath "$INSTDIR\docs"
  File "${STAGEDIR}\docs\*"

  SetOutPath "$INSTDIR"
  File "${STAGEDIR}\bootstrap.lock"
  File "${STAGEDIR}\CHANGELOG.md"
  File "${STAGEDIR}\README.md"
  File "${STAGEDIR}\README.en.md"
  File "${STAGEDIR}\LICENSE"
  File "${STAGEDIR}\LICENSE-MIT"
  File "${STAGEDIR}\LICENSE-APACHE"
  File "${STAGEDIR}\update_env.ps1"

  WriteUninstaller "$INSTDIR\uninstall.exe"

  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2

  ${If} $InstallMode == "AllUsers"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "DisplayName" "${APP_NAME} ${VERSION}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
    WriteRegDWORD HKLM "${UNINSTALL_KEY}" "VersionMajor" ${VERSION_MAJOR}
    WriteRegDWORD HKLM "${UNINSTALL_KEY}" "VersionMinor" ${VERSION_MINOR}
    WriteRegStr HKLM "${UNINSTALL_KEY}" "InstallDate" "${INSTALL_DATE}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "Publisher" "${PUBLISHER}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "URLInfoAbout" "${HOMEPAGE}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "HelpLink" "${HOMEPAGE}"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "URLUpdateInfo" "${HOMEPAGE}/releases"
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
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "VersionMajor" ${VERSION_MAJOR}
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "VersionMinor" ${VERSION_MINOR}
    WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallDate" "${INSTALL_DATE}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "Publisher" "${PUBLISHER}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "URLInfoAbout" "${HOMEPAGE}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "HelpLink" "${HOMEPAGE}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "URLUpdateInfo" "${HOMEPAGE}/releases"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\bin\zynxc.exe"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" "$\"$INSTDIR\uninstall.exe$\""
    WriteRegStr HKCU "${UNINSTALL_KEY}" "QuietUninstallString" "$\"$INSTDIR\uninstall.exe$\" /S"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallMode" "CurrentUser"
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "EstimatedSize" "$0"
  ${EndIf}
SectionEnd

Section "$(SecPathName)" SecPath
  StrCpy $AddToPath "1"
SectionEnd

Section /o "$(SecStdDirName)" SecStdDir
  StrCpy $SetStdDir "1"
SectionEnd

Section "$(SecShortcutsName)" SecShortcuts
  StrCpy $CreateShortcuts "1"
SectionEnd

Function ApplyCliSectionOverrides
  ${If} $CliPathMode == "1"
    !insertmacro SelectSection ${SecPath}
  ${ElseIf} $CliPathMode == "0"
    !insertmacro UnselectSection ${SecPath}
  ${EndIf}
  ${If} $CliStdDirMode == "1"
    !insertmacro SelectSection ${SecStdDir}
  ${ElseIf} $CliStdDirMode == "0"
    !insertmacro UnselectSection ${SecStdDir}
  ${EndIf}
  ${If} $CliShortcutsMode == "1"
    !insertmacro SelectSection ${SecShortcuts}
  ${ElseIf} $CliShortcutsMode == "0"
    !insertmacro UnselectSection ${SecShortcuts}
  ${EndIf}
FunctionEnd

Section "-ApplyEnvironmentAndShortcuts"
  StrCpy $EnvScriptPath "$INSTDIR\update_env.ps1"
  StrCpy $BinDirArg ""
  StrCpy $StdDirArg ""
  StrCpy $OldBinArg ""
  StrCpy $OldStdArg ""

  ; Migrate old directory env entries if upgrading to a new install location
  ${If} $PrevDir != ""
  ${AndIf} $PrevDir != $INSTDIR
    ${If} $PrevManagedPath == "1"
      StrCpy $OldBinArg '-RemoveOldBinDir "$PrevDir\bin"'
    ${EndIf}
    ${If} $PrevManagedStdDir == "1"
      StrCpy $OldStdArg '-RemoveOldStdDir "$PrevDir\std"'
    ${EndIf}
  ${EndIf}

  ${If} $AddToPath == "1"
    StrCpy $BinDirArg '-BinDir "$INSTDIR\bin"'
  ${EndIf}
  ${If} $SetStdDir == "1"
    StrCpy $StdDirArg '-StdDir "$INSTDIR\std"'
  ${EndIf}

  ; Add selected entries (and clean migrated old entries in the same call)
  ${If} $AddToPath == "1"
  ${OrIf} $SetStdDir == "1"
  ${OrIf} $OldBinArg != ""
  ${OrIf} $OldStdArg != ""
    nsExec::ExecToStack 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$EnvScriptPath" -Action add -Scope $EnvScope $BinDirArg $StdDirArg $OldBinArg $OldStdArg'
    Pop $EnvExitCode
    Pop $EnvOut
    ${If} $EnvExitCode != "0"
      DetailPrint "update_env.ps1 add failed ($EnvExitCode): $EnvOut"
      ${IfNot} ${Silent}
        MessageBox MB_OK|MB_ICONEXCLAMATION "$(ErrEnvUpdate)"
      ${EndIf}
      ; Do not mark newly added entries as managed when update failed
      StrCpy $AddToPath "0"
      StrCpy $SetStdDir "0"
    ${EndIf}
  ${EndIf}

  ; If repairing/reinstalling and user unchecked a previously managed env option, remove it
  StrCpy $BinDirArg ""
  StrCpy $StdDirArg ""
  ${If} $AddToPath == "0"
  ${AndIf} $PrevManagedPath == "1"
    StrCpy $BinDirArg '-BinDir "$INSTDIR\bin"'
  ${EndIf}
  ${If} $SetStdDir == "0"
  ${AndIf} $PrevManagedStdDir == "1"
    StrCpy $StdDirArg '-StdDir "$INSTDIR\std"'
  ${EndIf}
  ${If} $BinDirArg != ""
  ${OrIf} $StdDirArg != ""
    nsExec::ExecToStack 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$EnvScriptPath" -Action remove -Scope $EnvScope $BinDirArg $StdDirArg'
    Pop $EnvExitCode
    Pop $EnvOut
    ${If} $EnvExitCode != "0"
      DetailPrint "update_env.ps1 remove unchecked failed ($EnvExitCode): $EnvOut"
    ${EndIf}
  ${EndIf}

  ; Manage Start Menu shortcuts
  ${If} $CreateShortcuts == "1"
    CreateDirectory "$SMPROGRAMS\${APP_NAME}"
    CreateShortCut "$SMPROGRAMS\${APP_NAME}\${APP_NAME} Developer Prompt.lnk" "$SYSDIR\cmd.exe" '/k "set PATH=$INSTDIR\bin;%PATH% && zynxc --version && echo Zynx ready in %CD%"' "$INSTDIR\bin\zynxc.exe" 0
    CreateShortCut "$SMPROGRAMS\${APP_NAME}\${APP_NAME} README.lnk" "$INSTDIR\README.md"
    CreateShortCut "$SMPROGRAMS\${APP_NAME}\${APP_NAME} Documentation.lnk" "$INSTDIR\docs"
    CreateShortCut "$SMPROGRAMS\${APP_NAME}\Uninstall ${APP_NAME}.lnk" "$INSTDIR\uninstall.exe"
  ${Else}
    Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME} Developer Prompt.lnk"
    Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME} README.lnk"
    Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME} Documentation.lnk"
    Delete "$SMPROGRAMS\${APP_NAME}\Uninstall ${APP_NAME}.lnk"
    RMDir "$SMPROGRAMS\${APP_NAME}"
  ${EndIf}

  ${If} $InstallMode == "AllUsers"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "ManagedPath" "$AddToPath"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "ManagedStdDir" "$SetStdDir"
    WriteRegStr HKLM "${UNINSTALL_KEY}" "ManagedShortcuts" "$CreateShortcuts"
  ${Else}
    WriteRegStr HKCU "${UNINSTALL_KEY}" "ManagedPath" "$AddToPath"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "ManagedStdDir" "$SetStdDir"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "ManagedShortcuts" "$CreateShortcuts"
  ${EndIf}
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecCore} $(SecCoreDesc)
  !insertmacro MUI_DESCRIPTION_TEXT ${SecPath} $(SecPathDesc)
  !insertmacro MUI_DESCRIPTION_TEXT ${SecStdDir} $(SecStdDirDesc)
  !insertmacro MUI_DESCRIPTION_TEXT ${SecShortcuts} $(SecShortcutsDesc)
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
  ${Else}
    ReadRegStr $3 HKLM "${UNINSTALL_KEY}" "InstallMode"
    ${If} $3 == "AllUsers"
    ${AndIf} $1 == ""
      StrCpy $UninstMode "AllUsers"
    ${EndIf}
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
  SetOutPath "$TEMP"

  ${If} $UninstMode == "AllUsers"
    ReadRegStr $2 HKLM "${UNINSTALL_KEY}" "ManagedPath"
    ReadRegStr $3 HKLM "${UNINSTALL_KEY}" "ManagedStdDir"
    ReadRegStr $4 HKLM "${UNINSTALL_KEY}" "ManagedShortcuts"
  ${Else}
    ReadRegStr $2 HKCU "${UNINSTALL_KEY}" "ManagedPath"
    ReadRegStr $3 HKCU "${UNINSTALL_KEY}" "ManagedStdDir"
    ReadRegStr $4 HKCU "${UNINSTALL_KEY}" "ManagedShortcuts"
  ${EndIf}

  ${If} $2 == ""
    StrCpy $2 "1"
  ${EndIf}
  ${If} $3 == ""
    StrCpy $3 "0"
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

  ${If} $4 == "1"
    Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME} Developer Prompt.lnk"
    Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME} README.lnk"
    Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME} Documentation.lnk"
    Delete "$SMPROGRAMS\${APP_NAME}\Uninstall ${APP_NAME}.lnk"
    RMDir "$SMPROGRAMS\${APP_NAME}"
  ${EndIf}

  Delete "$INSTDIR\bin\zynxc.exe"
  Delete "$INSTDIR\bin\zxtest.exe"
  Delete "$INSTDIR\bin\zxfmt.exe"
  Delete "$INSTDIR\bin\zxdoc.exe"
  Delete "$INSTDIR\bin\zxdb.exe"
  Delete "$INSTDIR\bin\zxprof.exe"
  Delete "$INSTDIR\bin\zxpkg.exe"
  RMDir "$INSTDIR\bin"

  RMDir /r "$INSTDIR\std"

  Delete "$INSTDIR\docs\*"
  RMDir "$INSTDIR\docs"

  Delete "$INSTDIR\bootstrap.lock"
  Delete "$INSTDIR\CHANGELOG.md"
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
