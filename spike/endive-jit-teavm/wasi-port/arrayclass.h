#pragma once
#include <stdint.h>
#include "core.h"

extern int32_t teavm_isSupertypeOfArray(TeaVM_Class* superclass, TeaVM_Class* subclass);
extern TeaVM_Class* teavm_createArrayClass(TeaVM_Class* itemClass);
extern TeaVM_Class* teavm_getArrayClass(TeaVM_Class* itemClass);
extern int teavm_arrayClassCount();
extern TeaVM_Class* teavm_arrayClass(int32_t index);
// Track B patch (spike/endive-jit-teavm): the Class of an unmanaged type's literal (Address, a Structure, a Function),
// named by its string-pool slot; made once, instance-less (arrayclass.c)
extern TeaVM_Object* teavm_unmanagedClassObject(void* namePoolSlot);
