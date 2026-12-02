@echo off
setlocal

goto start

:download
rem branch url filename
echo Fetching %1 boot image from %2
where curl.exe >nul 2>&1
if not errorlevel 1 (
    curl.exe -L -f -o %3 %2
) else (
    cscript /nologo misc\http-get.vbs %2 %3
)
exit /b

:start
rem Check which branch we are on, or just assume master if we are not in a git repository
if defined CI_BRANCH (
    set GIT_BRANCH=%CI_BRANCH%
) else (
    for /f %%z in ('git rev-parse --abbrev-ref HEAD 2^>nul') do set GIT_BRANCH=%%z
    if not defined GIT_BRANCH (
        set GIT_BRANCH=master
    )
)

if "%1"=="/?" (
    goto usage
) else if "%1"=="" (
    set _git_pull=1
    set _compile_vm=1
    set _bootimage_type=download
    set _bootstrap_factor=1
) else if "%1"=="latest" (
    set _git_pull=1
    set _compile_vm=1
    set _bootimage_type=download
    set _bootstrap_factor=1
) else if "%1"=="update" (
    set _git_pull=1
    set _compile_vm=1
    set _bootimage_type=download
    set _bootstrap_factor=1
) else if "%1"=="compile" (
    set _git_pull=0
    set _compile_vm=1
    set _bootimage_type=current
    set _bootstrap_factor=0
) else if "%1"=="self-bootstrap" (
    set _git_pull=1
    set _compile_vm=0
    set _bootimage_type=make
    set _bootstrap_factor=1
) else if "%1"=="bootstrap" (
    set _git_pull=0
    set _compile_vm=0
    set _bootimage_type=current
    set _bootstrap_factor=1
) else if "%1"=="net-bootstrap" (
    set _git_pull=0
    set _compile_vm=1
    set _bootimage_type=download
    set _bootstrap_factor=1
) else if "%1"=="update-boot-image" (
    set _git_pull=0
    set _compile_vm=0
    set _bootimage_type=download
    set _bootstrap_factor=0
) else goto usage

if not exist Nmakefile goto wrongdir

where cl.exe >nul 2>&1
if errorlevel 1 goto nocl

rem Match Nmakefile's architecture detection (VSCMD_ARG_TGT_ARCH / Platform first, then cl banner)
set _arch=
if defined VSCMD_ARG_TGT_ARCH set _arch=%VSCMD_ARG_TGT_ARCH%
if not defined _arch if defined Platform set _arch=%Platform%

if /i "%_arch%"=="x86" (
    echo x86-32 cl.exe detected.
    set _bootimage=boot.windows-x86.32.image
) else if /i "%_arch%"=="Win32" (
    echo x86-32 cl.exe detected.
    set _bootimage=boot.windows-x86.32.image
) else if /i "%_arch%"=="x64" (
    echo x86-64 cl.exe detected.
    set _bootimage=boot.windows-x86.64.image
) else if /i "%_arch%"=="AMD64" (
    echo x86-64 cl.exe detected.
    set _bootimage=boot.windows-x86.64.image
) else if /i "%_arch%"=="arm64" (
    echo arm-64 cl.exe detected.
    set _bootimage=boot.windows-arm.64.image
) else (
    call cl 2>&1 | find "for x86" >nul
    if not errorlevel 1 (
        echo x86-32 cl.exe detected.
        set _bootimage=boot.windows-x86.32.image
    ) else (
        call cl 2>&1 | find "for x64" >nul
        if not errorlevel 1 (
            echo x86-64 cl.exe detected.
            set _bootimage=boot.windows-x86.64.image
        ) else (
            call cl 2>&1 | find "for ARM64" >nul
            if not errorlevel 1 (
                echo arm-64 cl.exe detected.
                set _bootimage=boot.windows-arm.64.image
            ) else goto nocl
        )
    )
)

if exist temp\staging.*.image (
    echo Deleting staging images from temp/...
    del temp\staging.*.image
    if errorlevel 1 goto fail
)

if "%_git_pull%"=="1" (
    echo Updating working copy from %GIT_BRANCH%...
    call git pull https://github.com/factor/factor %GIT_BRANCH%
    if errorlevel 1 goto fail
)

set _nmake_flags=
if not defined LTO if not defined DEBUG set _nmake_flags=LTO=1

if "%_compile_vm%"=="1" (
    echo Building vm...
    nmake /nologo /f Nmakefile clean
    if errorlevel 1 goto fail

    nmake /nologo /f Nmakefile %_nmake_flags%
    if errorlevel 1 goto fail
)

set _bootimage_url=https://downloads.factorcode.org/images/%GIT_BRANCH%/%_bootimage%
if "%_bootimage_type%"=="download" (
    call :download %GIT_BRANCH% %_bootimage_url% %_bootimage%
    if errorlevel 1 (
        echo boot image for branch %GIT_BRANCH% is not on server, trying master instead
        call :download master https://downloads.factorcode.org/images/master/%_bootimage% %_bootimage%
    )
    if errorlevel 1 goto fail
) else if "%_bootimage_type%"=="make" (
    echo Making boot image...
    .\factor.com -run=bootstrap.image %_bootimage%
    if errorlevel 1 goto fail
)

if "%_bootstrap_factor%"=="1" (
    echo Bootstrapping...
    .\factor.com -i=%_bootimage%
    if errorlevel 1 goto fail

    echo Copying fresh factor.image to factor.image.fresh.
    copy factor.image factor.image.fresh
    if errorlevel 1 goto fail
)

echo Build complete.
exit /b 0

:fail
echo Build failed.
exit /b 1

:wrongdir
echo build.cmd must be run from the root of the Factor source tree.
exit /b 1

:nocl
echo Unable to detect cl.exe target platform.
echo Make sure you're running within the Visual Studio or Windows SDK environment.
exit /b 1

:usage
echo Usage: build.cmd [command]
echo     Updates the working copy, cleans and builds the vm using nmake,
echo     fetches a boot image, and bootstraps factor.
echo:
echo     The branch that bootstraps is the one that is checked out locally.
echo:
echo     compile - recompile vm
echo     update - git pull, recompile vm, download a boot image, bootstrap
echo     self-bootstrap - git pull, make a boot image, bootstrap
echo     bootstrap - existing boot image, bootstrap
echo     net-bootstrap - recompile vm, download a boot image, bootstrap
echo     update-boot-image - get the boot image for the current branch
if "%1"=="/?" exit /b 0
exit /b 1
