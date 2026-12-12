/*
 * b40s-display: shows CPU temperature and package power on a B40S DIG cooler.
 * No window, no network, one USB report per second.
 *
 *   b40s-display.exe                 run (starts the elevated task if not elevated)
 *   b40s-display.exe --check          report sensor status to stdout, send nothing
 */
#include <windows.h>
#include <setupapi.h>
#include <hidsdi.h>
#include <shellapi.h>
#include <stdio.h>
#include <wchar.h>
#include "../protocol.h"
#include "../sensors.h"

#define TASK_NAME   L"B40S Cooler Display"
#define DEVICE_ID   L"vid_1a2c&pid_4d84"

/* AMD family 17h/19h registers. */
#define SMN_TCTL        0x00059800u
#define MSR_POWER_UNIT  0xC0010299u
#define MSR_PKG_ENERGY  0xC001029Bu

typedef HRESULT (WINAPI *open_fn)(HANDLE *);
typedef HRESULT (WINAPI *load_fn)(HANDLE, const UCHAR *, SIZE_T);
typedef HRESULT (WINAPI *exec_fn)(HANDLE, PCSTR, const ULONG64 *, SIZE_T, PULONG64, SIZE_T, PSIZE_T);

static HANDLE pawn, pci_mutex;
static exec_fn pawn_execute;

/* ---- sensors ------------------------------------------------------------ */

static BOOL pawn_read(const char *ioctl, ULONG64 address, ULONG64 *value)
{
    SIZE_T n = 0;
    return SUCCEEDED(pawn_execute(pawn, ioctl, &address, 1, value, 1, &n)) && n == 1;
}

static BOOL read_temperature(int *celsius)
{
    ULONG64 raw;
    BOOL ok;
    DWORD wait;

    /* Other monitoring tools share the SMN access registers. */
    wait = WaitForSingleObject(pci_mutex, 100);
    if (wait != WAIT_OBJECT_0 && wait != WAIT_ABANDONED) return FALSE;
    ok = pawn_read("ioctl_read_smn", SMN_TCTL, &raw);
    ReleaseMutex(pci_mutex);
    return ok && b40s_temperature((uint32_t)raw, celsius);
}

/* Average package power since the previous call. */
static BOOL read_power(int *watts)
{
    static double joules_per_unit;
    static DWORD last_energy;
    static LARGE_INTEGER last_time, frequency;
    ULONG64 raw;
    LARGE_INTEGER now;
    double seconds;
    BOOL ok, primed = last_time.QuadPart != 0;

    if (joules_per_unit == 0) {
        if (!pawn_read("ioctl_read_msr", MSR_POWER_UNIT, &raw)
            || !QueryPerformanceFrequency(&frequency)) return FALSE;
        joules_per_unit = b40s_energy_unit(raw);
    }
    if (!pawn_read("ioctl_read_msr", MSR_PKG_ENERGY, &raw) || !QueryPerformanceCounter(&now)) {
        last_time.QuadPart = 0;
        return FALSE;
    }
    /* QPC includes sleep and hibernation on Windows. */
    seconds = (double)(now.QuadPart - last_time.QuadPart) / (double)frequency.QuadPart;
    ok = primed && b40s_power(last_energy, (uint32_t)raw, joules_per_unit, seconds, watts);
    last_energy = (DWORD)raw;
    last_time = now;
    return ok;
}

/* Returns NULL on success, otherwise what went wrong. */
static const char *sensors_open(const wchar_t *folder)
{
    static UCHAR blob[64 * 1024];
    wchar_t path[MAX_PATH] = { 0 };
    HMODULE lib;
    HANDLE file;
    DWORD size = 0, bytes = sizeof path - sizeof *path;
    open_fn p_open;
    load_fn p_load;

    /*
     * From HKLM, not the environment: a user can change what an elevated task
     * inherits. (The shell's folder functions would work but load far more.)
     */
    if (RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion",
                     L"ProgramFilesDir", RRF_RT_REG_SZ, NULL, path, &bytes) != ERROR_SUCCESS)
        return "no Program Files folder";
    wcsncat(path, L"\\PawnIO\\PawnIOLib.dll", MAX_PATH - wcslen(path) - 1);
    lib = LoadLibraryExW(path, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!lib) return "PawnIO is not installed";
    p_open = (open_fn)(void *)GetProcAddress(lib, "pawnio_open");
    p_load = (load_fn)(void *)GetProcAddress(lib, "pawnio_load");
    pawn_execute = (exec_fn)(void *)GetProcAddress(lib, "pawnio_execute");
    if (!p_open || !p_load || !pawn_execute) return "unexpected PawnIOLib.dll";

    _snwprintf(path, MAX_PATH - 1, L"%ls\\AMDFamily17.bin", folder);
    file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (file == INVALID_HANDLE_VALUE) return "AMDFamily17.bin is missing";
    if (!ReadFile(file, blob, sizeof blob, &size, NULL)) size = 0;
    CloseHandle(file);
    if (size == 0 || size == sizeof blob) return "AMDFamily17.bin is unreadable";

    if (FAILED(p_open(&pawn))) return "cannot open the PawnIO driver (administrator rights?)";
    if (FAILED(p_load(pawn, blob, size))) return "driver rejected the module (unsupported CPU?)";

    pci_mutex = CreateMutexW(NULL, FALSE, L"Global\\Access_PCI");
    if (!pci_mutex) pci_mutex = OpenMutexW(SYNCHRONIZE | MUTEX_MODIFY_STATE, FALSE, L"Global\\Access_PCI");
    return pci_mutex ? NULL : "cannot open the PCI access mutex";
}

/* ---- display ------------------------------------------------------------ */

/* Vendor ID 1A2C is shared with keyboards, so the descriptor must match too. */
static BOOL is_display(HANDLE h)
{
    PHIDP_PREPARSED_DATA data;
    HIDD_ATTRIBUTES attributes = { sizeof attributes, 0, 0, 0 };
    HIDP_CAPS caps;
    BOOL match;

    if (!HidD_GetAttributes(h, &attributes) || attributes.VendorID != 0x1A2C
        || attributes.ProductID != 0x4D84 || !HidD_GetPreparsedData(h, &data)) return FALSE;
    match = HidP_GetCaps(data, &caps) == HIDP_STATUS_SUCCESS && caps.UsagePage == 0xFF01
            && caps.Usage == 1 && caps.FeatureReportByteLength == B40S_REPORT_LEN;
    HidD_FreePreparsedData(data);
    return match;
}

static HANDLE display_open(void)
{
    union { SP_DEVICE_INTERFACE_DETAIL_DATA_W d; BYTE raw[1024]; } detail;
    SP_DEVICE_INTERFACE_DATA iface = { 0 };
    HANDLE found = INVALID_HANDLE_VALUE;
    HDEVINFO set;
    GUID guid;
    DWORD i;

    iface.cbSize = sizeof iface;
    HidD_GetHidGuid(&guid);
    set = SetupDiGetClassDevsW(&guid, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) return found;
    for (i = 0; found == INVALID_HANDLE_VALUE && SetupDiEnumDeviceInterfaces(set, NULL, &guid, i, &iface); i++) {
        HANDLE h;
        detail.d.cbSize = sizeof detail.d;
        if (!SetupDiGetDeviceInterfaceDetailW(set, &iface, &detail.d, sizeof detail, NULL, NULL)) continue;
        _wcslwr(detail.d.DevicePath);
        if (!wcsstr(detail.d.DevicePath, DEVICE_ID)) continue;
        h = CreateFileW(detail.d.DevicePath, GENERIC_READ | GENERIC_WRITE,
                        FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
        if (h == INVALID_HANDLE_VALUE) continue;
        if (is_display(h)) found = h;
        else CloseHandle(h);
    }
    SetupDiDestroyDeviceInfoList(set);
    return found;
}

/* ---- program ------------------------------------------------------------ */

static BOOL is_elevated(void)
{
    TOKEN_ELEVATION e = { 0 };
    HANDLE token;
    DWORD n;

    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return FALSE;
    if (!GetTokenInformation(token, TokenElevation, &e, sizeof e, &n)) e.TokenIsElevated = 0;
    CloseHandle(token);
    return e.TokenIsElevated != 0;
}

/* The Startup entry runs without rights; the installed task does the work. */
static int start_task(void)
{
    wchar_t exe[MAX_PATH] = { 0 }, cmd[MAX_PATH + 64] = { 0 };
    STARTUPINFOW si = { 0 };
    PROCESS_INFORMATION pi;
    UINT n = GetSystemDirectoryW(exe, MAX_PATH);

    if (!n || n >= MAX_PATH) return 1;
    si.cb = sizeof si;
    wcsncat(exe, L"\\schtasks.exe", MAX_PATH - wcslen(exe) - 1);
    _snwprintf(cmd, MAX_PATH + 63, L"\"%ls\" /run /tn \"%ls\"", exe, TASK_NAME);
    if (!CreateProcessW(exe, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) return 1;
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return 0;
}

static BOOL write_line(const char *text)
{
    HANDLE out = GetStdHandle(STD_OUTPUT_HANDLE);
    DWORD bytes, length = (DWORD)strlen(text);

    return out && out != INVALID_HANDLE_VALUE
           && WriteFile(out, text, length, &bytes, NULL) && bytes == length
           && WriteFile(out, "\r\n", 2, &bytes, NULL) && bytes == 2;
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR command_line, int show)
{
    wchar_t folder[MAX_PATH] = { 0 }, ini[MAX_PATH] = { 0 }, *slash, **argv;
    BOOL check;
    const char *error;
    HANDLE display = INVALID_HANDLE_VALUE;
    BYTE report[B40S_REPORT_LEN];
    int argc = 0, fahrenheit, temp = 0, watts = 0, attempts = 0, good = 0;
    char line[128] = { 0 };

    (void)instance; (void)previous; (void)command_line; (void)show;
    if (!SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32)) return 1;

    argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv) return 1;
    check = argc == 2 && wcscmp(argv[1], L"--check") == 0;
    LocalFree(argv);
    if (argc != 1 && !check) return 1;
    if (!is_elevated()) return check ? 1 : start_task();

    if (!check) {
        HANDLE single_instance = CreateMutexW(NULL, FALSE, L"Global\\b40s-display");
        DWORD status = GetLastError();

        if (!single_instance) return 1;
        /* Keep the mutex handle open for the lifetime of the process. */
        if (status == ERROR_ALREADY_EXISTS) return 0;
    }

    if (!GetModuleFileNameW(NULL, folder, MAX_PATH - 1)) return 1;
    slash = wcsrchr(folder, L'\\');
    if (slash) *slash = 0;
    _snwprintf(ini, MAX_PATH - 1, L"%ls\\settings.ini", folder);
    fahrenheit = GetPrivateProfileIntW(L"display", L"fahrenheit", 0, ini) != 0;

    error = sensors_open(folder);
    if (error) {
        if (check) write_line(error);
        return 2;
    }
    read_power(&watts); /* first call only records the starting point */

    for (;;) {
        BOOL ok;
        Sleep(1000);
        ok = read_temperature(&temp);
        ok = read_power(&watts) && ok;

        if (check) {
            if (ok) {
                _snprintf(line, sizeof line - 1, "temp=%d C  package power=%d W", temp, watts);
                if (!write_line(line)) return 4;
                good++;
            }
            if (++attempts >= 5) {
                if (!good && !write_line("sensor reads failed")) return 4;
                display = display_open(); /* looks for it, sends nothing */
                if (!write_line(display == INVALID_HANDLE_VALUE ? "display: not found" : "display: found")) return 4;
                return good ? 0 : 3;
            }
            continue;
        }
        /* Send nothing on a bad read: the cooler switches off without data. */
        if (!ok) continue;
        if (display == INVALID_HANDLE_VALUE) display = display_open();
        if (display == INVALID_HANDLE_VALUE) continue;
        b40s_build_report(report, temp, watts, fahrenheit);
        if (!HidD_SetFeature(display, report, sizeof report)) {
            /* Unplugged or resumed from sleep: find it again next time. */
            CloseHandle(display);
            display = INVALID_HANDLE_VALUE;
        }
    }
}
