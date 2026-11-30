#include "arrayclass.h"
#include "arrayclass_gen.h"
#include "log.h"
#include <string.h>

/* Track B WASI port: a class's address is packed into an object header as (cls - teavm_beforeClasses) >> 3
   (core.h TEAVM_PACK_CLASS), so every class must be 8-aligned. On 64-bit hosts the pool's natural alignment
   gives that; on wasm32 it does not (4-byte pointers), so each pool entry is padded to an 8-aligned slot. */
typedef struct { alignas(8) TEAVM_OBJECT_CLASS cls; } teavm_DynamicClassSlot;
static teavm_DynamicClassSlot teavm_dynamicClassPool[TEAVM_DYNAMIC_CLASS_POOL_CAPACITY];
static int32_t teavm_dynamicClassPoolSize = INT32_C(0);

int32_t teavm_isSupertypeOfArray(TeaVM_Class* superclass, TeaVM_Class* subclass) {
    if (subclass->itemType == NULL) {
        return INT32_C(0);
    }
    return superclass->itemType->isSupertypeOf(superclass->itemType, subclass->itemType);
}

TeaVM_Class* teavm_getArrayClass(TeaVM_Class* itemType) {
    if (itemType->arrayType != NULL) {
        return itemType->arrayType;
    }
    return teavm_createArrayClass(itemType);
}

TeaVM_Class* teavm_createArrayClass(TeaVM_Class* itemType) {
    if (teavm_dynamicClassPoolSize + 1 >= TEAVM_DYNAMIC_CLASS_POOL_CAPACITY) {
        teavm_printWString(L"Metaspace size\n");
        abort();
    }
    TEAVM_OBJECT_CLASS* ptr = &teavm_dynamicClassPool[teavm_dynamicClassPoolSize++].cls;
    TeaVM_Class* classPtr = (TeaVM_Class*) ptr;
    classPtr->flags = 1;
    classPtr->modifiers = 0;
    classPtr->size = sizeof(void*);
    classPtr->itemType = itemType;
    classPtr->superclass = &TEAVM_OBJECT_CLASS_PTR.parent;
    classPtr->isSupertypeOf = &teavm_isSupertypeOfArray;
    classPtr->classObject = NULL;
    classPtr->next = teavm_firstClass;
    teavm_firstClass = classPtr;
    int32_t offset = sizeof(TeaVM_Class);
    int32_t limit = sizeof(TEAVM_OBJECT_CLASS);
    memcpy((char*) ptr + offset, (char*) &TEAVM_OBJECT_CLASS_PTR + offset, limit - offset);
    itemType->arrayType = &ptr->parent;
    return classPtr;
}

int teavm_arrayClassCount() {
    return teavm_dynamicClassPoolSize;
}

extern TeaVM_Class* teavm_arrayClass(int32_t index) {
    return &teavm_dynamicClassPool[index].cls.parent;
}

/* Track B patch (spike/endive-jit-teavm): the Class object of an unmanaged type's class literal. Released TeaVM's C
   backend wrote such a literal as teavm_getClassObject(NULL). TeaVM's own compiler, compiled by TeaVM, uses these
   literals as data (MethodReference(Class...), ValueType.parse(Class)), which needs getName(), isPrimitive() and
   getComponentType(): a named class with no instances, no item type and Object as its superclass. Made from the same
   pool as array classes (so it is 8-aligned and on the GC's class list); one per name (the name's string-pool slot
   is unique per string). */
static int32_t teavm_isSupertypeOfUnmanaged(TeaVM_Class* superclass, TeaVM_Class* subclass) {
    return superclass == subclass;
}

TeaVM_Object* teavm_unmanagedClassObject(void* namePoolSlot) {
    TeaVM_Object** name = (TeaVM_Object**) namePoolSlot;
    for (int32_t i = 0; i < teavm_dynamicClassPoolSize; ++i) {
        TeaVM_Class* existing = &teavm_dynamicClassPool[i].cls.parent;
        #if TEAVM_CLASS_NAME_USED
        if (existing->itemType == NULL && existing->name == name) {
        #else
        if (existing->itemType == NULL && existing->isSupertypeOf == &teavm_isSupertypeOfUnmanaged) {
        #endif
            return teavm_getClassObject(existing);
        }
    }
    if (teavm_dynamicClassPoolSize + 1 >= TEAVM_DYNAMIC_CLASS_POOL_CAPACITY) {
        teavm_printWString(L"Metaspace size\n");
        abort();
    }
    TEAVM_OBJECT_CLASS* ptr = &teavm_dynamicClassPool[teavm_dynamicClassPoolSize++].cls;
    TeaVM_Class* classPtr = (TeaVM_Class*) ptr;
    int32_t offset = sizeof(TeaVM_Class);
    int32_t limit = sizeof(TEAVM_OBJECT_CLASS);
    memcpy((char*) ptr + offset, (char*) &TEAVM_OBJECT_CLASS_PTR + offset, limit - offset);
    classPtr->flags = 0;
    classPtr->modifiers = 1;
    classPtr->size = 0;
    classPtr->tag = -1;
    #if TEAVM_CLASS_NAME_USED
        classPtr->name = name;
    #endif
    classPtr->itemType = NULL;
    classPtr->arrayType = NULL;
    classPtr->superclass = &TEAVM_OBJECT_CLASS_PTR.parent;
    classPtr->isSupertypeOf = &teavm_isSupertypeOfUnmanaged;
    classPtr->enumValues = NULL;
    classPtr->classObject = NULL;
    classPtr->next = teavm_firstClass;
    teavm_firstClass = classPtr;
    return teavm_getClassObject(classPtr);
}
