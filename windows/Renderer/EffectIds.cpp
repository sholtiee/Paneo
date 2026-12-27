// The SDK declares these effect CLSIDs with DEFINE_GUID. Instantiate them in
// exactly one translation unit; the d2d1 import library exports entry points only.
#include <windows.h>
#include <initguid.h>
#include <d2d1_1.h>
#include <d2d1effects.h>
