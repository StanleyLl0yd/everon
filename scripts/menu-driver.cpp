#include <windows.h>
#include <oleacc.h>
#include <oleauto.h>
#include <uiautomationclient.h>
#include <cstdio>
#include <cstdlib>
#include <cwchar>

template<class T> struct Com {
    T* p = nullptr;
    ~Com() { if (p) p->Release(); }
    Com() = default;
    Com(const Com&) = delete;
    Com& operator=(const Com&) = delete;
};

static bool owned_menu(HWND owner, HWND popup, DWORD pid) {
    DWORD a = 0, b = 0;
    const DWORD thread = GetWindowThreadProcessId(owner, &a);
    if (!thread || GetWindowThreadProcessId(popup, &b) != thread ||
        a != pid || b != pid || !IsWindowVisible(popup)) return false;
    wchar_t cls[32] = {};
    if (!GetClassNameW(popup, cls, 32) || wcscmp(cls, L"#32768")) return false;
    GUITHREADINFO info = {};
    info.cbSize = sizeof(info);
    return GetGUIThreadInfo(thread, &info) && info.hwndMenuOwner == owner &&
        (info.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE));
}

static HRESULT native_msaa(HWND owner, HWND popup, DWORD pid, const wchar_t* name) {
    Com<IAccessible> root;
    HRESULT hr = AccessibleObjectFromWindow(popup, OBJID_CLIENT, __uuidof(IAccessible),
        reinterpret_cast<void**>(&root.p));
    if (FAILED(hr) || !root.p) return FAILED(hr) ? hr : E_FAIL;
    long count = 0;
    hr = root.p->get_accChildCount(&count);
    if (FAILED(hr) || count < 1 || count > 64) return E_FAIL;
    for (long i = 1; i <= count; ++i) {
        VARIANT id = {};
        id.vt = VT_I4;
        id.lVal = i;
        Com<IDispatch> dispatch;
        Com<IAccessible> child;
        IAccessible* item = root.p;
        if (root.p->get_accChild(id, &dispatch.p) == S_OK && dispatch.p &&
            SUCCEEDED(dispatch.p->QueryInterface(__uuidof(IAccessible),
                reinterpret_cast<void**>(&child.p))) && child.p) {
            item = child.p;
            id.lVal = CHILDID_SELF;
        }
        BSTR title = nullptr;
        hr = item->get_accName(id, &title);
        const bool match = SUCCEEDED(hr) && title && wcscmp(title, name) == 0;
        SysFreeString(title);
        if (!match) continue;
        VARIANT role = {}, state = {};
        const bool eligible = item->get_accRole(id, &role) == S_OK &&
            item->get_accState(id, &state) == S_OK &&
            role.vt == VT_I4 && role.lVal == ROLE_SYSTEM_MENUITEM && state.vt == VT_I4 &&
            !(state.lVal & (STATE_SYSTEM_UNAVAILABLE | STATE_SYSTEM_INVISIBLE | STATE_SYSTEM_OFFSCREEN));
        VariantClear(&role);
        VariantClear(&state);
        if (!eligible || !owned_menu(owner, popup, pid)) return E_ACCESSDENIED;
        return item->accDoDefaultAction(id);
    }
    return DISP_E_MEMBERNOTFOUND;
}

static HRESULT native_uia(HWND owner, HWND popup, DWORD pid, const wchar_t* name) {
    Com<IUIAutomation> automation;
    HRESULT hr = CoCreateInstance(__uuidof(CUIAutomation), nullptr, CLSCTX_INPROC_SERVER,
        __uuidof(IUIAutomation), reinterpret_cast<void**>(&automation.p));
    if (FAILED(hr) || !automation.p) return FAILED(hr) ? hr : E_FAIL;
    Com<IUIAutomationElement> root, item;
    hr = automation.p->ElementFromHandle(popup, &root.p);
    if (FAILED(hr) || !root.p) return FAILED(hr) ? hr : E_FAIL;
    VARIANT value = {};
    value.vt = VT_BSTR;
    value.bstrVal = SysAllocString(name);
    if (!value.bstrVal) return E_OUTOFMEMORY;
    Com<IUIAutomationCondition> condition;
    hr = automation.p->CreatePropertyCondition(UIA_NamePropertyId, value, &condition.p);
    VariantClear(&value);
    if (FAILED(hr) || !condition.p) return FAILED(hr) ? hr : E_FAIL;
    hr = root.p->FindFirst(TreeScope_Descendants, condition.p, &item.p);
    if (FAILED(hr) || !item.p) return FAILED(hr) ? hr : DISP_E_MEMBERNOTFOUND;
    int process = 0;
    CONTROLTYPEID type = 0;
    BOOL enabled = FALSE, offscreen = TRUE;
    if (FAILED(item.p->get_CurrentProcessId(&process)) || static_cast<DWORD>(process) != pid ||
        FAILED(item.p->get_CurrentControlType(&type)) || type != UIA_MenuItemControlTypeId ||
        FAILED(item.p->get_CurrentIsEnabled(&enabled)) || !enabled ||
        FAILED(item.p->get_CurrentIsOffscreen(&offscreen)) || offscreen ||
        !owned_menu(owner, popup, pid)) return E_ACCESSDENIED;
    if (wcscmp(name, L"Quick timer") == 0) {
        Com<IUIAutomationExpandCollapsePattern> expand;
        hr = item.p->GetCurrentPatternAs(UIA_ExpandCollapsePatternId,
            __uuidof(IUIAutomationExpandCollapsePattern), reinterpret_cast<void**>(&expand.p));
        if (SUCCEEDED(hr) && expand.p) return expand.p->Expand();
    }
    Com<IUIAutomationInvokePattern> invoke;
    hr = item.p->GetCurrentPatternAs(UIA_InvokePatternId,
        __uuidof(IUIAutomationInvokePattern), reinterpret_cast<void**>(&invoke.p));
    if (SUCCEEDED(hr) && invoke.p) return invoke.p->Invoke();
    return FAILED(hr) ? hr : DISP_E_MEMBERNOTFOUND;
}

int main(int argc, char** argv) {
    if (argc != 5) return 2;
    const auto owner = reinterpret_cast<HWND>(static_cast<UINT_PTR>(strtoull(argv[1], nullptr, 10)));
    const auto popup = reinterpret_cast<HWND>(static_cast<UINT_PTR>(strtoull(argv[2], nullptr, 10)));
    const DWORD pid = static_cast<DWORD>(strtoul(argv[3], nullptr, 10));
    wchar_t name[128] = {};
    if (!pid || !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, argv[4], -1, name, 128) ||
        !owned_menu(owner, popup, pid)) return 3;
    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (FAILED(hr)) return 4;
    hr = native_msaa(owner, popup, pid, name);
    std::printf("Native MSAA: 0x%08lx\n", static_cast<unsigned long>(hr));
    if (hr == DISP_E_MEMBERNOTFOUND) {
        hr = native_uia(owner, popup, pid, name);
        std::printf("Native UI Automation: 0x%08lx\n", static_cast<unsigned long>(hr));
    }
    CoUninitialize();
    return hr == S_OK ? 0 : 5;
}
