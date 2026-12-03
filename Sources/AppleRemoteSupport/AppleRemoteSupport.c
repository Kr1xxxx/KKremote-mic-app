#include "AppleRemoteSupport.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hid/IOHIDDevice.h>
#include <IOKit/hid/IOHIDLib.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>

#define SAY_APPLE_REMOTE_MAX_TOUCH_DEVICES 32

typedef const void *MTDeviceRef;

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex;
    int32_t state;
    int32_t fingerID;
    int32_t handID;
    MTVector normalizedVector;
    float zTotal;
    int32_t field9;
    float angle;
    float majorAxis;
    float minorAxis;
    MTVector absoluteVector;
    int32_t field14;
    int32_t field15;
    float zDensity;
} MTTouch;

typedef CFArrayRef (*MTDeviceCreateListFunction)(void);
typedef bool (*MTDeviceIsBuiltInFunction)(MTDeviceRef device);
typedef int32_t (*MTDeviceGetSensorSurfaceDimensionsFunction)(
    MTDeviceRef device,
    int32_t *width,
    int32_t *height
);
typedef io_service_t (*MTDeviceGetServiceFunction)(MTDeviceRef device);
typedef int32_t (*MTDeviceStartFunction)(MTDeviceRef device, int32_t mode);
typedef int32_t (*MTDeviceStopFunction)(MTDeviceRef device);
typedef void (*MTFrameCallback)(
    MTDeviceRef device,
    MTTouch touches[],
    int32_t touchCount,
    double timestamp,
    int32_t frame,
    void *context
);
typedef void (*MTRegisterCallbackFunction)(
    MTDeviceRef device,
    MTFrameCallback callback,
    void *context
);
typedef void (*MTUnregisterCallbackFunction)(MTDeviceRef device, MTFrameCallback callback);

struct SAYAppleRemoteTouchSession {
    pthread_mutex_t lock;
    pthread_cond_t callbackCond;
    bool syncInitialized;
    bool active;
    size_t activeCallbacks;
    void *framework;
    MTDeviceRef devices[SAY_APPLE_REMOTE_MAX_TOUCH_DEVICES];
    uint64_t sourceIDs[SAY_APPLE_REMOTE_MAX_TOUCH_DEVICES];
    size_t deviceCount;
    SAYAppleRemoteTouchCallback callback;
    void *context;
    MTDeviceCreateListFunction createList;
    MTDeviceIsBuiltInFunction isBuiltIn;
    MTDeviceGetSensorSurfaceDimensionsFunction getDimensions;
    MTDeviceGetServiceFunction getService;
    MTDeviceStartFunction startDevice;
    MTDeviceStopFunction stopDevice;
    MTRegisterCallbackFunction registerCallback;
    MTUnregisterCallbackFunction unregisterCallback;
};

static uint64_t SAYAppleRemoteRegistryUInt64(io_service_t service, CFStringRef key) {
    if (service == IO_OBJECT_NULL) {
        return 0;
    }
    CFTypeRef property = IORegistryEntryCreateCFProperty(
        service,
        key,
        kCFAllocatorDefault,
        0
    );
    if (property == NULL || CFGetTypeID(property) != CFNumberGetTypeID()) {
        if (property != NULL) {
            CFRelease(property);
        }
        return 0;
    }
    uint64_t result = 0;
    CFNumberGetValue((CFNumberRef)property, kCFNumberSInt64Type, &result);
    CFRelease(property);
    return result;
}

static void SAYAppleRemoteTouchFrame(
    MTDeviceRef device,
    MTTouch touches[],
    int32_t touchCount,
    double timestamp,
    int32_t frame,
    void *context
) {
    (void)frame;
    SAYAppleRemoteTouchSession *session = context;
    if (session == NULL) {
        return;
    }

    pthread_mutex_lock(&session->lock);
    if (!session->active || session->callback == NULL) {
        pthread_mutex_unlock(&session->lock);
        return;
    }
    session->activeCallbacks++;
    SAYAppleRemoteTouchCallback callback = session->callback;
    void *callbackContext = session->context;
    uint64_t sourceID = 0;
    for (size_t index = 0; index < session->deviceCount; index++) {
        if (session->devices[index] == device) {
            sourceID = session->sourceIDs[index];
            break;
        }
    }
    pthread_mutex_unlock(&session->lock);

    SAYAppleRemoteTouchContact contacts[16];
    int32_t count = 0;
    if (touches != NULL && touchCount > 0) {
        for (int32_t index = 0; index < touchCount && count < 16; index++) {
            const MTTouch touch = touches[index];
            if (touch.state != 3 && touch.state != 4) {
                continue;
            }
            contacts[count].identifier = touch.fingerID;
            contacts[count].normalizedX = touch.normalizedVector.position.x;
            contacts[count].normalizedY = touch.normalizedVector.position.y;
            contacts[count].contactSize = touch.zTotal;
            contacts[count].hasContactSize = touch.zTotal > 0;
            count++;
        }
    }

    callback(contacts, count, timestamp, sourceID, callbackContext);

    pthread_mutex_lock(&session->lock);
    if (session->activeCallbacks > 0) {
        session->activeCallbacks--;
    }
    if (session->activeCallbacks == 0) {
        pthread_cond_broadcast(&session->callbackCond);
    }
    pthread_mutex_unlock(&session->lock);
}

static bool SAYAppleRemoteResolveSymbols(SAYAppleRemoteTouchSession *session) {
    session->createList = (MTDeviceCreateListFunction)dlsym(session->framework, "MTDeviceCreateList");
    session->isBuiltIn = (MTDeviceIsBuiltInFunction)dlsym(session->framework, "MTDeviceIsBuiltIn");
    session->getDimensions = (MTDeviceGetSensorSurfaceDimensionsFunction)dlsym(
        session->framework,
        "MTDeviceGetSensorSurfaceDimensions"
    );
    session->getService = (MTDeviceGetServiceFunction)dlsym(
        session->framework,
        "MTDeviceGetService"
    );
    session->startDevice = (MTDeviceStartFunction)dlsym(session->framework, "MTDeviceStart");
    session->stopDevice = (MTDeviceStopFunction)dlsym(session->framework, "MTDeviceStop");
    session->registerCallback = (MTRegisterCallbackFunction)dlsym(
        session->framework,
        "MTRegisterContactFrameCallbackWithRefcon"
    );
    session->unregisterCallback = (MTUnregisterCallbackFunction)dlsym(
        session->framework,
        "MTUnregisterContactFrameCallback"
    );
    return session->createList != NULL
        && session->getService != NULL
        && session->getDimensions != NULL
        && session->startDevice != NULL
        && session->stopDevice != NULL
        && session->registerCallback != NULL
        && session->unregisterCallback != NULL;
}

SAYAppleRemoteTouchSession *SAYAppleRemoteTouchSessionCreate(
    SAYAppleRemoteTouchCallback callback,
    void *context
) {
    SAYAppleRemoteTouchSession *session = calloc(1, sizeof(SAYAppleRemoteTouchSession));
    if (session == NULL) {
        return NULL;
    }
    if (pthread_mutex_init(&session->lock, NULL) != 0) {
        free(session);
        return NULL;
    }
    if (pthread_cond_init(&session->callbackCond, NULL) != 0) {
        pthread_mutex_destroy(&session->lock);
        free(session);
        return NULL;
    }
    session->syncInitialized = true;
    session->callback = callback;
    session->context = context;
    session->framework = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
        RTLD_LOCAL | RTLD_LAZY
    );
    if (session->framework == NULL || !SAYAppleRemoteResolveSymbols(session)) {
        SAYAppleRemoteTouchSessionDestroy(session);
        return NULL;
    }
    return session;
}

bool SAYAppleRemoteTouchSessionStart(SAYAppleRemoteTouchSession *session) {
    if (session == NULL) {
        return false;
    }
    SAYAppleRemoteTouchSessionStop(session);
    CFArrayRef devices = session->createList();
    if (devices == NULL) {
        return false;
    }

    pthread_mutex_lock(&session->lock);
    session->active = true;
    pthread_mutex_unlock(&session->lock);

    const CFIndex deviceCount = CFArrayGetCount(devices);
    bool startedAny = false;
    for (CFIndex index = 0; index < deviceCount; index++) {
        MTDeviceRef device = CFArrayGetValueAtIndex(devices, index);
        int32_t width = 0;
        int32_t height = 0;
        if (device == NULL || session->getDimensions(device, &width, &height) != 0) {
            continue;
        }
        const int32_t maximumDimension = width > height ? width : height;
        const bool isBuiltIn = session->isBuiltIn != NULL && session->isBuiltIn(device);
        if (isBuiltIn || maximumDimension <= 0 || maximumDimension >= 6000) {
            continue;
        }
        io_service_t service = session->getService(device);
        const uint64_t sourceID = SAYAppleRemoteRegistryUInt64(
            service,
            CFSTR("LocationID")
        );

        pthread_mutex_lock(&session->lock);
        if (session->deviceCount >= SAY_APPLE_REMOTE_MAX_TOUCH_DEVICES) {
            pthread_mutex_unlock(&session->lock);
            break;
        }
        const size_t slot = session->deviceCount;
        CFRetain(device);
        session->devices[slot] = device;
        session->sourceIDs[slot] = sourceID;
        session->deviceCount++;
        pthread_mutex_unlock(&session->lock);

        session->registerCallback(device, SAYAppleRemoteTouchFrame, session);
        const bool started = session->startDevice(device, 0) == 0;
        if (!started) {
            session->unregisterCallback(device, SAYAppleRemoteTouchFrame);
            pthread_mutex_lock(&session->lock);
            for (size_t i = 0; i < session->deviceCount; i++) {
                if (session->devices[i] == device) {
                    const size_t last = session->deviceCount - 1;
                    session->devices[i] = session->devices[last];
                    session->sourceIDs[i] = session->sourceIDs[last];
                    session->devices[last] = NULL;
                    session->sourceIDs[last] = 0;
                    session->deviceCount--;
                    break;
                }
            }
            pthread_mutex_unlock(&session->lock);
            CFRelease(device);
            continue;
        }
        startedAny = true;
    }
    CFRelease(devices);
    if (!startedAny) {
        pthread_mutex_lock(&session->lock);
        session->active = false;
        pthread_mutex_unlock(&session->lock);
    }
    return startedAny;
}

void SAYAppleRemoteTouchSessionStop(SAYAppleRemoteTouchSession *session) {
    if (session == NULL) {
        return;
    }
    MTDeviceRef devicesToStop[SAY_APPLE_REMOTE_MAX_TOUCH_DEVICES];
    size_t count = 0;

    pthread_mutex_lock(&session->lock);
    session->active = false;
    count = session->deviceCount;
    for (size_t index = 0; index < count; index++) {
        devicesToStop[index] = session->devices[index];
        session->devices[index] = NULL;
        session->sourceIDs[index] = 0;
    }
    session->deviceCount = 0;
    pthread_mutex_unlock(&session->lock);

    for (size_t index = 0; index < count; index++) {
        MTDeviceRef device = devicesToStop[index];
        if (device == NULL) {
            continue;
        }
        if (session->unregisterCallback != NULL) {
            session->unregisterCallback(device, SAYAppleRemoteTouchFrame);
        }
        if (session->stopDevice != NULL) {
            session->stopDevice(device);
        }
    }

    pthread_mutex_lock(&session->lock);
    while (session->activeCallbacks > 0) {
        pthread_cond_wait(&session->callbackCond, &session->lock);
    }
    pthread_mutex_unlock(&session->lock);

    for (size_t index = 0; index < count; index++) {
        if (devicesToStop[index] != NULL) {
            CFRelease(devicesToStop[index]);
        }
    }
}

uint64_t SAYAppleRemoteTouchSourceIDForHIDDevice(const void *device) {
    if (device == NULL) {
        return 0;
    }
    io_service_t service = IOHIDDeviceGetService((IOHIDDeviceRef)device);
    if (service == IO_OBJECT_NULL) {
        return 0;
    }
    return SAYAppleRemoteRegistryUInt64(service, CFSTR("LocationID"));
}

void SAYAppleRemoteTouchSessionDestroy(SAYAppleRemoteTouchSession *session) {
    if (session == NULL) {
        return;
    }
    SAYAppleRemoteTouchSessionStop(session);
    pthread_mutex_lock(&session->lock);
    session->callback = NULL;
    session->context = NULL;
    pthread_mutex_unlock(&session->lock);
    if (session->framework != NULL) {
        dlclose(session->framework);
    }
    if (session->syncInitialized) {
        pthread_cond_destroy(&session->callbackCond);
        pthread_mutex_destroy(&session->lock);
    }
    free(session);
}
