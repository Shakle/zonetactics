#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <cwctype>
#include <string>
#include <vector>

namespace
{
constexpr wchar_t kAppTitle[] = L"Global War — Тактика Зоны (Zone Tactics)";

std::wstring getModuleDirectory()
{
    std::vector<wchar_t> buf(MAX_PATH);
    for (;;)
    {
        DWORD len = GetModuleFileNameW(nullptr, buf.data(), static_cast<DWORD>(buf.size()));
        if (len == 0)
            return {};
        if (len < buf.size() - 1)
        {
            std::wstring path(buf.data(), len);
            if (path.rfind(L"\\\\?\\", 0) == 0)
            {
                if (path.rfind(L"\\\\?\\UNC\\", 0) == 0)
                    path = L"\\\\" + path.substr(8);
                else
                    path = path.substr(4);
            }
            const size_t pos = path.find_last_of(L"\\/");
            if (pos == std::wstring::npos)
                return {};
            path.resize(pos + 1);
            if (!path.empty() && path.back() != L'\\')
                path.push_back(L'\\');
            return path;
        }
        buf.resize(buf.size() * 2);
    }
}

std::wstring stripTrailingSlashes(const std::wstring& dir)
{
    std::wstring s = dir;
    while (s.size() > 3 && (s.back() == L'\\' || s.back() == L'/'))
        s.pop_back();
    if (s.size() == 3 && s[1] == L':' && (s[2] == L'\\' || s[2] == L'/'))
        s.pop_back();
    return s;
}

std::wstring parentDirectory(const std::wstring& dirWithTrailingSlash)
{
    const std::wstring trimmed = stripTrailingSlashes(dirWithTrailingSlash);
    const size_t pos = trimmed.find_last_of(L"\\/");
    if (pos == std::wstring::npos)
        return {};
    std::wstring parent = trimmed.substr(0, pos + 1);
    if (!parent.empty() && parent.back() != L'\\')
        parent.push_back(L'\\');
    return parent;
}

std::wstring leafName(const std::wstring& dirWithTrailingSlash)
{
    const std::wstring trimmed = stripTrailingSlashes(dirWithTrailingSlash);
    const size_t pos = trimmed.find_last_of(L"\\/");
    if (pos == std::wstring::npos)
        return trimmed;
    return trimmed.substr(pos + 1);
}

bool fileExists(const std::wstring& path)
{
    const DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

bool dirExists(const std::wstring& path)
{
    const DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

bool hasNonAscii(const std::wstring& s)
{
    for (wchar_t ch : s)
    {
        if (static_cast<unsigned int>(ch) > 127U)
            return true;
    }
    return false;
}

bool hasNonWhitespace(const wchar_t* s)
{
    if (!s)
        return false;
    for (const wchar_t* p = s; *p != L'\0'; ++p)
    {
        if (!std::iswspace(*p))
            return true;
    }
    return false;
}

bool hasEnvironmentValue(const wchar_t* name)
{
    wchar_t value[2]{};
    // Returns 0 for a missing or empty variable, otherwise the length copied or the size needed.
    return GetEnvironmentVariableW(name, value, 2) != 0;
}

// Steam sets these for the program in the game's launch options.
bool launchedBySteam()
{
    return hasEnvironmentValue(L"SteamAppId") || hasEnvironmentValue(L"SteamGameId");
}

class SubstGuard
{
public:
    SubstGuard() = default;
    ~SubstGuard()
    {
        if (m_active)
        {
            DefineDosDeviceW(
                DDD_REMOVE_DEFINITION | DDD_EXACT_MATCH_ON_REMOVE,
                m_driveName.c_str(),
                m_target.c_str());
        }
    }

    SubstGuard(const SubstGuard&) = delete;
    SubstGuard& operator=(const SubstGuard&) = delete;

    bool mount(const std::wstring& dirWithTrailingSlash)
    {
        std::wstring target = dirWithTrailingSlash;
        while (target.size() > 3 && (target.back() == L'\\' || target.back() == L'/'))
            target.pop_back();

        const DWORD drives = GetLogicalDrives();
        for (wchar_t letter = L'Z'; letter >= L'D'; --letter)
        {
            const DWORD bit = 1UL << (letter - L'A');
            if ((drives & bit) != 0)
                continue;

            std::wstring driveName;
            driveName.push_back(letter);
            driveName.push_back(L':');
            if (DefineDosDeviceW(0, driveName.c_str(), target.c_str()))
            {
                m_driveName = driveName;
                m_target = target;
                m_active = true;
                return true;
            }
        }
        return false;
    }

    bool active() const { return m_active; }
    std::wstring root() const { return m_active ? (m_driveName + L"\\") : std::wstring{}; }

private:
    bool m_active = false;
    std::wstring m_driveName;
    std::wstring m_target;
};

void showError(const std::wstring& message)
{
    MessageBoxW(nullptr, message.c_str(), kAppTitle, MB_OK | MB_ICONERROR);
}

void prependBinPaths(const std::wstring& effectiveRoot, const std::wstring& relAddonDir)
{
    const std::wstring prefix =
        effectiveRoot + relAddonDir + L"\\bin;" + effectiveRoot + L"bin;";
    const DWORD needed = GetEnvironmentVariableW(L"PATH", nullptr, 0);
    if (needed == 0)
    {
        SetEnvironmentVariableW(L"PATH", prefix.c_str());
        return;
    }

    std::vector<wchar_t> current(needed);
    const DWORD copied = GetEnvironmentVariableW(L"PATH", current.data(), needed);
    std::wstring newPath = prefix;
    if (copied > 0)
        newPath.append(current.data(), copied);
    SetEnvironmentVariableW(L"PATH", newPath.c_str());
}
} // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR lpCmdLine, int)
{
    const std::wstring exeDir = getModuleDirectory();
    if (exeDir.empty())
    {
        showError(
            L"Не удалось определить папку запуска.\n\n"
            L"Failed to determine the launcher directory.");
        return 1;
    }

    std::wstring gameRoot;
    std::wstring relAddonDir;
    if (fileExists(exeDir + L"bin\\xrEngine.exe") || dirExists(exeDir + L"gamedata"))
    {
        const std::wstring p1 = parentDirectory(exeDir);
        const std::wstring p2 = p1.empty() ? std::wstring{} : parentDirectory(p1);
        if (!p1.empty() && fileExists(p1 + L"fsgame.ltx"))
        {
            gameRoot = p1;
            relAddonDir = leafName(exeDir);
        }
        else if (!p2.empty() && fileExists(p2 + L"fsgame.ltx"))
        {
            gameRoot = p2;
            relAddonDir = leafName(p1) + L"\\" + leafName(exeDir);
        }
        else
        {
            showError(
                L"Файл fsgame.ltx не найден в родительской папке Global War.\n"
                L"Распакуйте архив аддона в папку Global War 0.5.5 так, чтобы файл находился в addons\\zonetactics\\Start-ZT.exe.\n\n"
                L"fsgame.ltx was not found in the parent Global War folder.\n"
                L"Extract the addon archive into Global War 0.5.5 so the launcher is at addons\\zonetactics\\Start-ZT.exe.");
            return 1;
        }
    }
    else if (fileExists(exeDir + L"fsgame.ltx") && dirExists(exeDir + L"addons\\zonetactics"))
    {
        gameRoot = exeDir;
        relAddonDir = L"addons\\zonetactics";
    }
    else
    {
        showError(
            L"Не найдены файлы аддона и fsgame.ltx.\n"
            L"Распакуйте архив аддона в папку Global War 0.5.5 так, чтобы появилась папка addons\\zonetactics\\.\n\n"
            L"Addon files and fsgame.ltx were not found.\n"
            L"Extract the addon archive into Global War 0.5.5 so that addons\\zonetactics\\ is created.");
        return 1;
    }

    if (relAddonDir.empty() || hasNonAscii(relAddonDir))
    {
        showError(
            L"Имя папки аддона должно содержать только латинские символы (например, addons\\zonetactics\\).\n\n"
            L"The addon folder name must use ASCII/Latin characters only (for example, addons\\zonetactics\\).");
        return 1;
    }

    if (!fileExists(gameRoot + relAddonDir + L"\\bin\\xrEngine.exe"))
    {
        showError(
            L"Файл " + relAddonDir + L"\\bin\\xrEngine.exe не найден.\n"
            L"Убедитесь, что вы распаковали полную Windows x64 сборку аддона в Global War 0.5.5.\n\n"
            + relAddonDir + L"\\bin\\xrEngine.exe was not found.\n"
            L"Make sure you extracted the full Windows x64 addon archive into Global War 0.5.5.");
        return 1;
    }

    if (!dirExists(gameRoot + relAddonDir + L"\\gamedata"))
    {
        showError(
            L"Папка " + relAddonDir + L"\\gamedata не найдена.\n"
            L"Распакуйте архив аддона полностью в папку Global War 0.5.5.\n\n"
            + relAddonDir + L"\\gamedata folder was not found.\n"
            L"Extract the full addon archive into Global War 0.5.5.");
        return 1;
    }

    SubstGuard subst;
    std::wstring effectiveRoot = gameRoot;
    if (hasNonAscii(gameRoot) && subst.mount(gameRoot))
        effectiveRoot = subst.root();

    prependBinPaths(effectiveRoot, relAddonDir);

    const std::wstring exePath = effectiveRoot + relAddonDir + L"\\bin\\xrEngine.exe";
    std::wstring cmdLine =
        L"\"" + exePath + L"\" -addon_gamedata \"" + relAddonDir + L"\\gamedata\"";
    if (hasNonWhitespace(lpCmdLine))
    {
        cmdLine.push_back(L' ');
        cmdLine.append(lpCmdLine);
    }

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    const BOOL ok = CreateProcessW(
        exePath.c_str(),
        &cmdLine[0],
        nullptr,
        nullptr,
        FALSE,
        0,
        nullptr,
        effectiveRoot.c_str(),
        &si,
        &pi);

    if (!ok)
    {
        const DWORD err = GetLastError();
        showError(
            L"Не удалось запустить xrEngine.exe (код ошибки: " + std::to_wstring(err) + L").\n\n"
            L"Failed to start xrEngine.exe (error code: " + std::to_wstring(err) + L").");
        return 1;
    }

    // Under Steam stay alive until the game exits: Steam may treat the exit of the program it started
    // as the end of the game and drop the "in game" status.
    if (subst.active() || launchedBySteam())
        WaitForSingleObject(pi.hProcess, INFINITE);

    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return 0;
}
