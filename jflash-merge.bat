@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion

rem 始终在脚本所在目录查找待合并文件
cd /d "%~dp0"

:: Author: @boa-z
:: Date: 2026-07-16
:: Version: 2.5

rem --- 配置区 ---
rem J-Flash.exe 的完整路径，可根据安装位置修改
set "JFLASH_PATH=C:\Program Files\SEGGER\JLink\JFlash.exe"

rem 默认合并地址
set DEFAULT_MERGE_ADDR=0x8008000
set MERGE_ADDR=%DEFAULT_MERGE_ADDR%
rem --- 配置区结束 ---
rem --- 检查 JFlash 是否可用 ---
:check_jflash
if exist "!JFLASH_PATH!" goto :jflash_ok

rem 兼容 SEGGER 不同版本的默认安装目录
for %%p in (
    "C:\Program Files\SEGGER\JLink\JFlash.exe"
    "C:\Program Files\SEGGER\Flasher\JFlash.exe"
    "C:\Program Files (x86)\SEGGER\JLink\JFlash.exe"
    "C:\Program Files (x86)\SEGGER\Flasher\JFlash.exe"
) do (
    if exist "%%~p" (
        set "JFLASH_PATH=%%~p"
        goto :jflash_ok
    )
)

echo.
echo [^!^!] 未找到 JFlash.exe^!
echo      已检查默认安装目录和 PATH 环境变量
echo.
where JFlash.exe >nul 2>nul
if !errorlevel! equ 0 (
    for /f "delims=" %%p in ('where JFlash.exe 2^>nul') do (
        if exist "%%p" (
            set "JFLASH_PATH=%%p"
            echo  已自动找到 JFlash.exe: %%p
            goto :jflash_ok
        )
    )
)

echo.
echo  解决方法:
echo    1. 确认已安装 SEGGER J-Flash
echo    2. 修改安装路径，请编辑文件头 JFLASH_PATH 变量
echo.
pause
exit /b

:jflash_ok
echo [OK] JFlash.exe 位置: !JFLASH_PATH!
echo.



rem --- 配置合并地址（预设 + 自定义）---
:prompt_merge_menu
echo.
echo ------------------------------------------
echo  请选择合并地址:
echo    1^) 0x8002000
echo    2^) 0x8004000
echo    3^) 0x8008000  ^(默认^)
echo    4^) 自定义输入
echo ------------------------------------------
set "MERGE_CHOICE="
set /p MERGE_CHOICE="请输入选项 [1-4] (直接回车=3): "

if not defined MERGE_CHOICE set "MERGE_CHOICE=3"

if "%MERGE_CHOICE%"=="1" (
    set "MERGE_ADDR=0x8002000"
    goto :addr_config_done
)
if "%MERGE_CHOICE%"=="2" (
    set "MERGE_ADDR=0x8004000"
    goto :addr_config_done
)
if "%MERGE_CHOICE%"=="3" (
    set "MERGE_ADDR=%DEFAULT_MERGE_ADDR%"
    goto :addr_config_done
)
if "%MERGE_CHOICE%"=="4" goto :prompt_custom_addr

echo.
echo  [!] 错误: 请输入 1~4 之间的数字（或直接回车）。
goto :prompt_merge_menu


:prompt_custom_addr
set "USER_INPUT_ADDR="
set /p USER_INPUT_ADDR="请输入自定义合并地址 (回车使用默认 [%DEFAULT_MERGE_ADDR%]): "

rem 如果用户直接回车，则使用默认值
if not defined USER_INPUT_ADDR (
    set "MERGE_ADDR=%DEFAULT_MERGE_ADDR%"
    goto :addr_config_done
)

rem --- 开始线性验证流程 ---
rem 1. 检查前缀是否为 "0x"
if /i "!USER_INPUT_ADDR:~0,2!" neq "0x" goto :addr_validation_failed

rem 2. 提取十六进制部分并检查长度是否为7
set "HEX_PART=!USER_INPUT_ADDR:~2!"
rem   检查是否有第8个字符 (不应有)
if not "!HEX_PART:~7!"=="" goto :addr_validation_failed
rem   检查是否有第7个字符 (必须有)
if "!HEX_PART:~6!"=="" goto :addr_validation_failed

rem 3. 检查内容是否为有效的十六进制数
set /a "test=0x!HEX_PART!" 2>nul
if !errorlevel! neq 0 goto :addr_validation_failed

rem --- 所有检查通过 ---
set "MERGE_ADDR=!USER_INPUT_ADDR!"
goto :addr_config_done

:addr_validation_failed
echo.
echo  [!] 错误: 输入的地址格式无效!
echo      格式必须为 0x 后跟7位十六进制数 (例如: 0x8008000)。
echo      请重新输入。
goto :prompt_custom_addr


:addr_config_done
echo.
echo   [√] 已确认合并地址: %MERGE_ADDR%
echo ------------------------------------------
echo.
rem --- 合并地址配置结束 ---


rem 检查 Bootloader 文件是否存在
echo 正在搜索当前目录下的 .hex 文件作为 Bootloader...
set bl_count=0
for /f "delims=" %%f in ('dir /b *.hex 2^>nul') do (
    set /a bl_count+=1
    set "bl_file[!bl_count!]=%%f"
    echo !bl_count!. %%f
)

if %bl_count% equ 0 (
    echo.
    echo 错误: 当前目录下未找到任何 .hex 文件作为 Bootloader!
    echo 请确保 Bootloader 文件和本脚本在同一目录下。
    echo.
    pause
    exit /b
)

set /p bl_choice="请选择 Bootloader 文件的数字编号: "
set "BOOTLOADER_FILE="
for /L %%i in (1,1,%bl_count%) do (
    if "!bl_choice!"=="%%i" set "BOOTLOADER_FILE=!bl_file[%%i]!"
)
if not defined BOOTLOADER_FILE (
    echo.
    echo 输入无效，请输入 1 到 %bl_count% 之间的数字。
    pause
    exit /b
)

echo.
echo 正在搜索当前目录下的 .bin 文件...
echo.

rem 1. 查找并列出所有的 .bin 文件
set count=0
for /f "delims=" %%f in ('dir /b *.bin 2^>nul') do (
    set /a count+=1
    set "file[!count!]=%%f"
    echo !count!. %%f
)

echo.

rem 2. 根据文件数量决定下一步操作
if %count% equ 0 (
    echo 未找到任何 .bin 文件。
    pause
    exit /b
)

if %count% equ 1 (
    echo 找到唯一一个 .bin 文件，已自动选择。
    set APP_FILE=!file[1]!
)

if %count% gtr 1 (
    set /p choice="找到多个 .bin 文件，请输入数字选择要合并的程序文件: "
    rem 验证输入是否为有效数字
    set "APP_FILE="
    for /L %%i in (1,1,%count%) do (
        if "!choice!"=="%%i" set "APP_FILE=!file[%%i]!"
    )
    if not defined APP_FILE (
        echo.
        echo 输入无效，请输入 1 到 %count% 之间的数字。
        pause
        exit /b
    )
)

echo.
echo ------------------------------------------
echo         即将执行合并操作
echo ------------------------------------------
echo   引导 (Bootloader): !BOOTLOADER_FILE!
echo   程序 (Application): !APP_FILE!
echo   合并地址: %MERGE_ADDR%
echo ------------------------------------------
echo.


rem 3. 从引导文件名中提取日期（8位连续数字），如20211021
set "TODAY="
rem 去掉扩展名，获取文件名主干
set "FNAME=!BOOTLOADER_FILE:.hex=!"
echo 正在分析文件名: !FNAME!

rem 计算文件名长度
set "FNAME_LEN=0"
:calc_length
if not "!FNAME:~%FNAME_LEN%,1!"=="" (
    set /a FNAME_LEN+=1
    goto :calc_length
)

rem 遍历文件名的每个位置，查找20开头的8位日期
set /a MAX_POS=FNAME_LEN-7
for /L %%i in (0,1,!MAX_POS!) do (
    set "CANDIDATE=!FNAME:~%%i,8!"
    
    rem 检查是否以20开头
    if "!CANDIDATE:~0,2!"=="20" (
        rem 验证年月日格式
        set "YEAR_PART=!CANDIDATE:~2,2!"
        set "MONTH_PART=!CANDIDATE:~4,2!"
        set "DAY_PART=!CANDIDATE:~6,2!"
        
        rem 基本验证：年份应该是数字，月份1-12，日期1-31
        if "!YEAR_PART!" geq "00" if "!YEAR_PART!" leq "99" (
            if "!MONTH_PART!" geq "01" if "!MONTH_PART!" leq "12" (
                if "!DAY_PART!" geq "01" if "!DAY_PART!" leq "31" (
                    set "TODAY=!CANDIDATE!"
                    echo 在位置 %%i 找到日期: !TODAY!
                    goto :date_extraction_done
                )
            )
        )
    )
)

:date_extraction_done
if "!TODAY!"=="" (
    echo 未能从文件名中提取到日期，使用默认日期。
    set "TODAY=19190810"
) else (
    echo 成功提取到日期: !TODAY!
)

set /p USER_DATE=检测到引导文件日期为 [!TODAY!]，按回车确认或输入新日期: 
if not "!USER_DATE!"=="" set "TODAY=!USER_DATE!"

rem 使用选择的 .bin 文件名作为基础名 (去掉 .bin 后缀)
echo APP_FILE: !APP_FILE!
set "APP_BASENAME=!APP_FILE:~0,-4!"
echo APP_BASENAME: !APP_BASENAME!
set "OUTPUT_FILE=!APP_BASENAME!(引导!TODAY!-二合一).hex"

:: echo 正在生成输出文件: !OUTPUT_FILE!
echo Generating output file: !OUTPUT_FILE!
echo.

"!JFLASH_PATH!" -open"!BOOTLOADER_FILE!" -merge"!APP_FILE!",!MERGE_ADDR! -saveas"!OUTPUT_FILE!" -exit

if errorlevel 1 (
    echo.
    echo [!] 合并失败，J-Flash 返回错误代码 !errorlevel!。
    pause
    exit /b 1
)

echo.
echo 合并完成！
pause
