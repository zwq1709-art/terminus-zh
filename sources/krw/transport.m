#import "transport.h"

#import <dlfcn.h>
#import <objc/message.h>
#import <unistd.h>

static NSString* const kTransportErrorDomain = @"com.0xjohnny.krw.transport";
static const NSUInteger kLoadRetryLimit = 5;
static const long kPendingUnloadHighWater = 4;
static const useconds_t kLoadRetryDelayUS = 400 * 1000;
static const int64_t kUnloadDelayNS = 1500 * NSEC_PER_MSEC;
static const NSTimeInterval kLoadAdmissionTimeout = 30.0;
static const NSTimeInterval kCloneLoadTimeout = 60.0;
/*
 * This is the compiler-service envelope used by the native H12 and H13
 * carriers. The compiler output is not used. Compilation makes the service
 * copy the sibling carrier into aned's trusted clone directory, from which
 * the carrier loads without a client sandbox token.
 */
static NSString* const kCloneMLIRBase64 = @"TUzvUg1NTElSMjIuMC4wZ2l0AAEfBQMHBwMHHQUJAQkLDxMXA7OVEwOVDw8PDwsLCwsLjwuPCw/zCwsPCwsPCw8LCwsLCwsL"
                                          @"GwsLEwsLCwsLCwsLCwsTCwsLDwsLHwsPCwcTCxsLEzMLMwsLDzMLCwsLFwsDEw8jCw8HEw8PGwLGBREFABEBBR2PkREBAQUN"
                                          @"DQkFDwURBRMlC0EBAAAAAAAAAEAAAAAAAAAAAQAAAAAAAAABAAAAAAAAAAUVJQtBABAAAAAAAABAAAAAAAAAAEAAAAAAAAAA"
                                          @"AgAAAAAAAAAFFxEFAQM7HwEhIyUZJykrLS8BMQEzNTc5Oz0/GUFDRQdHAUkbSwFNAU8bUQFTAVUDV1lbA10HX2FjB2VnaWtt"
                                          @"AQUZBRsRAR0FHQUfEQ0BBSERAQ0FIwUlBScFKQUrAQEFLREB6PE5BgUvBTERB4ICBTMFNQU3BTkFOwU9BT8FQQVDBUURASID"
                                          @"BUcFSQVLEQEJBU0FTxEBEIDABkAFUREPAQVTHwMDc3UFVQMFd3mDhQVXAQV7fwMLCQsNAw99ERMVFwVZAwsJCw0DD4ERExUX"
                                          @"BVsFXQEDhwMLCQsNAw+JERMVFwVfDREFYQVjF5OqAwEFZQEKBBsJBQICBQUJAQkBBgQJGwMRBwEKAgECBAUFAwMDAwRVBQFR"
                                          @"bx0BBwRDAwEFA1EFcQMHBC0DBwsFBwUHBQAFBgUDAwUBAwcEBQMFBgMBBQEAKhVn8gMFKTcPNTUNER8vGTspMS1PVys3MzVL"
                                          @"Qz0fLy8pHQoCJS81QTMZNT8LEQ0LFxkPCQsPEQltcHMAYnVpbHRpbgBtb2R1bGUAZnVuYwBhZGQAcmV0dXJuAGVsZW1lbnRU"
                                          @"eXBlAGludGVybGVhdmUAbmFtZQBzaGFwZQBzdHJpZGVzAGgxNGcAbXBzLmFkZFVuaXF1ZUlkVG9NTElSTG9jYXRpb25zAG1w"
                                          @"cy5hbGxvd2VkQ29tcHV0ZURldmljZXMAbXBzLmFuZUFyY2gAbXBzLmFuZUJvbmRlZENvbXBpbGVNb2RlAG1wcy5hbmVDb21w"
                                          @"aWxlclNwYXRpYWxTcGxpdHRpbmcAbXBzLmFuZUVuYWJsZUZXVG9GV1NpZ25hbABtcHMuYW5lRW5hYmxlTGF0ZUxhdGNoAG1w"
                                          @"cy5hbmVSZWdpb25zU0hBADdERjY4ODIyMjk5Q0NFRTRBNDgxOUMyNDc0Njc3OEFBMUZENDA2MENBMUNBQkEwNkQ1M0I0MzAw"
                                          @"NzQyMjNCQTJfRTNCMEM0NDI5OEZDMUMxNDlBRkJGNEM4OTk2RkI5MjQyN0FFNDFFNDY0OUI5MzRDQTQ5NTk5MUI3ODUyQjg1"
                                          @"NQBtcHMuY2FsbGFibGVzAG1wcy5jb21waWxlck9wdGlvbnMAbXBzLmRldmljZUFyY2hpdGVjdHVyZQBtcHMuZGV2aWNlR1BV"
                                          @"Q29yZUNvdW50AG1wcy5kZXZpY2VUeXBlAG1wcy5lbmFibGVBTkVDSFdSYW5rUHJvbW90aW9uAG1wcy5lbmFibGVBTkVDVmFs"
                                          @"aWRhdGlvbldvcmtmbG93AG1wcy5lbmFibGVDb21waWxlUmVzb3VyY2VzRm9yUGFja2FnZQBtcHMuZW5hYmxlTUxJUkRpYWdu"
                                          @"b3N0aWNzAG1wcy5lbmFibGVQYXJhbGxlbEVuY29kZQBtcHMuZW5hYmxlU2hhcGVFcXVpdmFsZW5jZQBtcHMuaW5jbHVkZURl"
                                          @"YnVnSW5mbwBtcHMubWF4aW11bU51bWJlck9mUGFyYWxsZWxFbmNvZGluZ1JlZ2lvbnMAbXBzLm1pbmltdW1OdW1iZXJPZk9w"
                                          @"c0luUGFyYWxsZWxSZWdpb24AbXBzLm9wdGltaXphdGlvbkxldmVsAG1wcy5vcHRpbWl6YXRpb25Qcm9maWxlAG1wcy5wcmVm"
                                          @"ZXJyZWREZXZpY2UAbXBzLnJlZHVjZWRQcmVjaXNpb25GYXN0TWF0aABtcHMuc2RrSW5mbwBtcHMuc2hhcGVGdW5jdGlvbkNv"
                                          @"dW50AG1wcy51c2VBTkVMTElSAGlvX2luZm8AaW5wdXQAbWFpbl9BTkVfcmVnaW9uXzBfMF9fYXJnMABtYWluX0FORV9yZWdp"
                                          @"b25fMF8wX19hcmcxAG91dHB1dABtYWluX0FORV9yZWdpb25fMF8wX19vdXQ6MABtYWluX0FORV9yZWdpb25fMF8wAHoAKG1w"
                                          @"c0ZpbGVMb2MpOiAvQXBwbGVJbnRlcm5hbC9MaWJyYXJ5L0J1aWxkUm9vdHMvNH5DYXg0dWdDckhmMWtCODVGS2hvMXRZbDhh"
                                          @"UURiVmJHZ2pudmNUMmcvTGlicmFyeS9DYWNoZXMvY29tLmFwcGxlLnhicy9UZW1wb3JhcnlEaXJlY3RvcnkuSDZKN2cwL1Nv"
                                          @"dXJjZXMvTWV0YWxQZXJmb3JtYW5jZVNoYWRlcnNHcmFwaC9tcHNncmFwaC9NZXRhbFBlcmZvcm1hbmNlU2hhZGVyc0dyYXBo"
                                          @"L0NvcmUvRmlsZXMvTVBTR3JhcGhVdGlsaXRpZXMubW0ACBUFBQEBCwGLAY0B";

static NSData* clone_mlir_for_architecture(NSString* architecture, BOOL legacyMPSDialect) {
    NSData* decoded = [[NSData alloc] initWithBase64EncodedString:kCloneMLIRBase64 options:0];
    NSMutableData* retargeted = [decoded mutableCopy];
    NSData* oldArchitecture = [@"h14g" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange range = [retargeted rangeOfData:oldArchitecture options:0 range:NSMakeRange(0, retargeted.length)];
    if (decoded.length != 1917 || range.location == NSNotFound) return nil;
    NSData* replacement = [[architecture stringByAppendingString:@"g"] dataUsingEncoding:NSASCIIStringEncoding];
    if (replacement.length != 4) return nil;
    [retargeted replaceBytesInRange:range withBytes:replacement.bytes length:replacement.length];
    if (legacyMPSDialect && retargeted.length > 0x1b) {
        uint8_t* bytes = retargeted.mutableBytes;
        if (bytes[0x1b] == 0x1d) {
            // Older compilers accept MPS patch version 0x1b, not 0x1d.
            bytes[0x1b] = 0x1b;
        }
    }
    return [retargeted copy];
}

@interface KRWModelLoadResult ()
@property(nonatomic, strong) id model;
@property(nonatomic, strong) NSDictionary* options;
@property(nonatomic, strong) NSData* data;
@property(nonatomic, strong) NSURL* url;
@property(nonatomic) BOOL claimed;
@end

@implementation KRWModelLoadResult
@end

static BOOL is_transient_resource_error(NSError* error) {
    for (unsigned depth = 0; error && depth < 4; ++depth) {
        NSError* cursor = error;
        if ([cursor.domain isEqualToString:@"com.apple.appleneuralengine"] && (cursor.code == 54 || cursor.code == 6)) {
            return YES;
        }
        id next = cursor.userInfo[NSUnderlyingErrorKey];
        error = [next isKindOfClass:NSError.class] ? next : nil;
    }
    return NO;
}

static NSError* transport_error(NSString* description) {
    return [NSError errorWithDomain:kTransportErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey : description ?: @"ANE transport error"}];
}

static id safe_value(id object, NSString* key) {
    if (!object || key.length == 0) return nil;
    @try {
        return [object valueForKey:key];
    } @catch (__unused NSException* exception) {
        return nil;
    }
}

static BOOL hydrate_cloned_model(id model, NSDictionary* attributes, uint64_t programHandle, uint64_t intermediateHandle, char queueDepth, uint32_t numInputs, uint32_t numOutputs,
                                 NSString* cacheIdentifier) {
    Class controllerClass = NSClassFromString(@"_ANEDeviceController");
    Class programClass = NSClassFromString(@"_ANEProgramForEvaluation");
    Class mapperClass = NSClassFromString(@"_ANEProgramIOSurfacesMapper");
    SEL updateSelector = NSSelectorFromString(@"updateModelAttributes:state:programHandle:intermediateBufferHandle:queueDepth:numInputs:numOutputs:");
    SEL controllerSelector = NSSelectorFromString(@"controllerWithProgramHandle:");
    SEL programSelector = NSSelectorFromString(@"programWithController:intermediateBufferHandle:queueDepth:");
    SEL mapperSelector = NSSelectorFromString(@"mapperWithController:");
    SEL setProgramSelector = NSSelectorFromString(@"setProgram:");
    SEL setMapperSelector = NSSelectorFromString(@"setMapper:");
    SEL setCacheSelector = NSSelectorFromString(@"setCacheURLIdentifier:");
    if (!controllerClass || !programClass || !mapperClass || ![model respondsToSelector:updateSelector] || ![model respondsToSelector:setProgramSelector] ||
        ![model respondsToSelector:setMapperSelector]) {
        return NO;
    }
    void (*update)(id, SEL, id, uint64_t, uint64_t, uint64_t, char, uint32_t, uint32_t) = (void (*)(id, SEL, id, uint64_t, uint64_t, uint64_t, char, uint32_t, uint32_t))objc_msgSend;
    update(model, updateSelector, attributes ?: @{}, 3, programHandle, intermediateHandle, queueDepth, numInputs, numOutputs);
    if ([model respondsToSelector:setCacheSelector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(model, setCacheSelector, cacheIdentifier);
    }
    id controller = ((id (*)(id, SEL, uint64_t))objc_msgSend)(controllerClass, controllerSelector, programHandle);
    id program = ((id (*)(id, SEL, id, uint64_t, char))objc_msgSend)(programClass, programSelector, controller, intermediateHandle, queueDepth);
    id mapper = ((id (*)(id, SEL, id))objc_msgSend)(mapperClass, mapperSelector, controller);
    if (!controller || !program || !mapper) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(model, setProgramSelector, program);
    ((void (*)(id, SEL, id))objc_msgSend)(model, setMapperSelector, mapper);
    return YES;
}

static BOOL direct_load_cloned_model(id connection, id model, NSDictionary* options, unsigned int qos, KRWModelLoadResult* result) {
    result.loaded = NO;
    result.exceptionRaised = NO;
    result.loadError = nil;
    result.programHandle = 0;
    result.numInputs = 0;
    result.numOutputs = 0;
    SEL selector = NSSelectorFromString(@"loadModel:sandboxExtension:options:qos:withReply:");
    if (!connection || ![connection respondsToSelector:selector]) {
        result.loadError = transport_error(@"aned clone connection lacks direct-load selector");
        return NO;
    }
    __block BOOL success = NO;
    __block BOOL hydrated = NO;
    __block NSError* replyError = nil;
    __block uint64_t programHandle = 0;
    __block uint32_t numInputs = 0;
    __block uint32_t numOutputs = 0;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    void (^reply)(BOOL, NSDictionary*, uint64_t, uint64_t, char, unsigned int, unsigned int, NSString*, NSError*) =
        ^(BOOL ok, NSDictionary* attributes, uint64_t handle, uint64_t intermediateHandle, char queueDepth, unsigned int inputs, unsigned int outputs, NSString* cacheIdentifier, NSError* error) {
          success = ok;
          replyError = error;
          programHandle = handle;
          numInputs = inputs;
          numOutputs = outputs;
          if (ok) {
              hydrated = hydrate_cloned_model(model, attributes, handle, intermediateHandle, queueDepth, inputs, outputs, cacheIdentifier);
          }
          dispatch_semaphore_signal(done);
        };
    NSException* caught = nil;
    @try {
        ((void (*)(id, SEL, id, id, NSDictionary*, unsigned int, id))objc_msgSend)(connection, selector, model, nil, options, qos, reply);
    } @catch (NSException* exception) {
        caught = exception;
    }
    long waitResult = caught ? 0 : dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCloneLoadTimeout * NSEC_PER_SEC)));
    if (caught) {
        result.exceptionRaised = YES;
        return NO;
    }
    if (waitResult != 0) {
        replyError = transport_error(@"timed out waiting for direct clone load reply");
        success = NO;
    } else if (success && !hydrated) {
        replyError = transport_error(@"cloned ANE model loaded but runtime hydration failed");
        success = NO;
    }
    result.loaded = success;
    result.loadError = replyError;
    result.programHandle = programHandle;
    result.numInputs = numInputs;
    result.numOutputs = numOutputs;
    return success;
}

@interface KRWTransport () {
    id _client;
    Class _modelClass;
    SEL _modelSelector;
    SEL _loadSelector;
    SEL _unloadSelector;
    SEL _handleSelector;
    dispatch_queue_t _cleanupQueue;
    dispatch_group_t _unloadGroup;
    dispatch_semaphore_t _loadSlots;
    NSString* _lastUnloadFailure;
    NSURL* _modelDirectory;
    NSString* _cloneArchitecture;
    NSData* _cloneMLIR;
    NSData* _legacyCloneMLIR;
    unsigned int _qos;
    NSUInteger _sequence;
}
@property(nonatomic, copy, readwrite) NSString* errorMessage;
@end

@implementation KRWTransport

- (BOOL)fail:(NSString*)message {
    self.errorMessage = message ?: @"ANE transport error";
    return NO;
}

- (BOOL)startForTarget:(const KRWTarget*)target {
    @synchronized(self) {
        if (_client) return YES;
        if (!target) return [self fail:@"missing derived target"];
        void* framework = dlopen("/System/Library/PrivateFrameworks/AppleNeuralEngine.framework/AppleNeuralEngine", RTLD_NOW | RTLD_LOCAL);
        Class clientClass = NSClassFromString(@"_ANEClient");
        Class qosClass = NSClassFromString(@"_ANEQoSMapper");
        _modelClass = NSClassFromString(@"_ANEModel");
        if (!framework || !clientClass || !qosClass || !_modelClass) return [self fail:@"private ANE framework/classes unavailable"];
        SEL qosSelector = NSSelectorFromString(@"aneDefaultTaskQoS");
        SEL sharedSelector = NSSelectorFromString(@"sharedConnection");
        _modelSelector = NSSelectorFromString(@"modelAtURL:key:");
        _loadSelector = NSSelectorFromString(@"loadModel:options:qos:error:");
        _unloadSelector = NSSelectorFromString(@"unloadModel:options:qos:error:");
        _handleSelector = NSSelectorFromString(@"programHandle");
        if (![(id)qosClass respondsToSelector:qosSelector] || ![(id)clientClass respondsToSelector:sharedSelector] || ![(id)_modelClass respondsToSelector:_modelSelector])
            return [self fail:@"private ANE selectors unavailable"];
        _qos = ((unsigned int (*)(id, SEL))objc_msgSend)((id)qosClass, qosSelector);
        _client = ((id (*)(id, SEL))objc_msgSend)((id)clientClass, sharedSelector);
        if (!_client || _qos != 0x15U || ![_client respondsToSelector:_loadSelector] || ![_client respondsToSelector:_unloadSelector])
            return [self fail:[NSString stringWithFormat:@"ANE client/qos mismatch (%u)", _qos]];
        _cloneArchitecture = target->cloneArchitecture ? @(target->cloneArchitecture) : nil;
        _cloneMLIR = _cloneArchitecture ? clone_mlir_for_architecture(_cloneArchitecture, NO) : nil;
        _legacyCloneMLIR = _cloneArchitecture ? clone_mlir_for_architecture(_cloneArchitecture, YES) : nil;
        if (_cloneArchitecture) {
            SEL modelWithConstants = NSSelectorFromString(@"modelAtURL:key:mpsConstants:");
            SEL compileSelector = NSSelectorFromString(@"compileModel:options:qos:error:");
            SEL connectionSelector = NSSelectorFromString(@"connectionForLoadingModel:options:");
            if (![(id)_modelClass respondsToSelector:modelWithConstants] || ![_client respondsToSelector:compileSelector] || ![_client respondsToSelector:connectionSelector] || !_cloneMLIR ||
                !_legacyCloneMLIR)
                return [self fail:@"ANE compiler-clone transport unavailable"];
        }
        NSURL* support = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
        _modelDirectory = [support URLByAppendingPathComponent:@"krw-models" isDirectory:YES];
        NSError* directoryError = nil;
        if (![[NSFileManager defaultManager] createDirectoryAtURL:_modelDirectory withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
            return [self fail:directoryError.localizedDescription];
        }
        _cleanupQueue = dispatch_queue_create("com.0xjohnny.krw.ane-cleanup", DISPATCH_QUEUE_SERIAL);
        _unloadGroup = dispatch_group_create();
        _loadSlots = dispatch_semaphore_create(kPendingUnloadHighWater);
        return YES;
    }
}

- (void)performUnload:(KRWModelLoadResult*)result {
    @synchronized(result) {
        if (result.claimed) return;
        result.claimed = YES;
    }
    @autoreleasepool {
        NSError* unloadError = nil;
        uint64_t handleAfter = UINT64_MAX;
        NSString* failure = nil;
        @try {
            @synchronized(self) {
                ((BOOL (*)(id, SEL, id, id, unsigned int, NSError**))objc_msgSend)(_client, _unloadSelector, result.model, result.options, _qos, &unloadError);
                handleAfter = ((uint64_t (*)(id, SEL))objc_msgSend)(result.model, _handleSelector);
                if (handleAfter == 0) {
                    [[NSFileManager defaultManager] removeItemAtURL:result.url error:nil];
                    result.model = nil;
                    result.options = nil;
                    result.data = nil;
                    result.url = nil;
                } else {
                    failure = [NSString stringWithFormat:@"ANE unload left handle %llu (%@)", handleAfter, unloadError.localizedDescription ?: @"unknown"];
                }
            }
        } @catch (NSException* exception) {
            failure = [NSString stringWithFormat:@"ANE unload raised %@", exception.description ?: @"unknown exception"];
        } @finally {
            @synchronized(self) {
                if (failure.length) {
                    _lastUnloadFailure = [failure copy];
                }
            }
            dispatch_semaphore_signal(_loadSlots);
            dispatch_group_leave(_unloadGroup);
        }
    }
}

- (void)scheduleUnload:(KRWModelLoadResult*)result model:(id)model options:(NSDictionary*)options data:(NSData*)data url:(NSURL*)url {
    result.model = model;
    result.options = options;
    result.data = data;
    result.url = url;
    // Unobserved callers keep the conservative, device-bounded fallback.
    // A caller that has synchronously observed its exact mapped store may ask
    // for immediate teardown through acknowledgeObservedLoadResult:.
    dispatch_group_enter(_unloadGroup);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kUnloadDelayNS), _cleanupQueue, ^{
      [self performUnload:result];
    });
}

- (void)acknowledgeObservedLoadResult:(KRWModelLoadResult*)result {
    if (!result.programHandle || !result.model) return;
    dispatch_async(_cleanupQueue, ^{
      [self performUnload:result];
    });
}

- (BOOL)drainPendingUnloadsWithTimeout:(NSTimeInterval)timeout {
    if (!(timeout > 0)) return [self fail:@"ANE unload drain timeout must be positive"];
    if (!_client) return YES;
    if (dispatch_group_wait(_unloadGroup, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)))) return [self fail:@"ANE unload drain timed out"];
    NSString* lastFailure = nil;
    @synchronized(self) {
        lastFailure = [_lastUnloadFailure copy];
    }
    if (lastFailure.length) return [self fail:[NSString stringWithFormat:@"ANE unload failed: %@", lastFailure]];
    return YES;
}

- (BOOL)waitForLoadCapacityWithTimeout:(NSTimeInterval)timeout {
    if (!_client || !_loadSlots || !(timeout > 0)) return [self fail:@"ANE load admission is unavailable"];
    if (dispatch_semaphore_wait(_loadSlots, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)))) return [self fail:@"ANE load admission timed out"];
    NSString* lastFailure = nil;
    @synchronized(self) {
        lastFailure = [_lastUnloadFailure copy];
    }
    if (lastFailure.length) {
        dispatch_semaphore_signal(_loadSlots);
        return [self fail:[NSString stringWithFormat:@"ANE load admission found failed unload: %@", lastFailure]];
    }
    return YES;
}

- (KRWModelLoadResult*)loadClonedModelData:(NSData*)data operation:(NSString*)operationName {
    if (!operationName) {
        [self fail:@"invalid model operation"];
        return nil;
    }
    NSString* uuid = NSUUID.UUID.UUIDString;
    NSUInteger sequence = ++_sequence;
    // The compiler copies this package into aned's clone directory. Terminus
    // uses that trusted copy of the carrier, not the compiler output.
    NSString* packageName = [NSString stringWithFormat:@"%04lu-%@-%@.anepackage", (unsigned long)sequence, operationName, uuid];
    NSURL* packageURL = [_modelDirectory URLByAppendingPathComponent:packageName isDirectory:YES];
    NSFileManager* fileManager = NSFileManager.defaultManager;
    NSError* setupError = nil;
    if (![fileManager createDirectoryAtURL:packageURL withIntermediateDirectories:NO attributes:nil error:&setupError]) {
        [self fail:setupError.localizedDescription];
        return nil;
    }
    NSString* architecture = _cloneArchitecture;
    NSString* carrierName = [NSString stringWithFormat:@"carrier.%@.espresso.hwx", architecture.uppercaseString];
    NSDictionary* architectureOptions = @{
        @"TargetArchitecture" : architecture,
        @"UseExtendedMachoFormat" : @YES,
    };
    NSDictionary* compilerPlist = @{
        @"all" : architectureOptions,
        architecture : architectureOptions,
    };
    NSData* compilerData = [NSPropertyListSerialization dataWithPropertyList:compilerPlist format:NSPropertyListXMLFormat_v1_0 options:0 error:&setupError];
    NSData* mlirData = _cloneMLIR;
    NSURL* compilerURL = [packageURL URLByAppendingPathComponent:@"compiler_options.plist"];
    NSURL* mlirURL = [packageURL URLByAppendingPathComponent:@"main_ANE_region_0_0.bc.mlir"];
    NSURL* carrierURL = [packageURL URLByAppendingPathComponent:carrierName];
    BOOL packageReady = compilerData && mlirData && [compilerData writeToURL:compilerURL options:NSDataWritingAtomic error:&setupError] &&
                        [mlirData writeToURL:mlirURL options:NSDataWritingAtomic error:&setupError] && [data writeToURL:carrierURL options:NSDataWritingAtomic error:&setupError];
    if (!packageReady) {
        [fileManager removeItemAtURL:packageURL error:nil];
        [self fail:setupError.localizedDescription ?: @"failed to construct compiler-clone package"];
        return nil;
    }
    SEL modelSelector = NSSelectorFromString(@"modelAtURL:key:mpsConstants:");
    NSDictionary* compileOptions = @{
        @"kANEFModelType" : @"kANEFModelANECIR",
        @"kANEFCompilerOptionsFilenameKey" : @"compiler_options.plist",
        @"kANEFNetPlistFilenameKey" : @"main_ANE_region_0_0.bc.mlir",
        @"kANEFTargetArchitectureKey" : architecture,
        @"kANEFRetainModelsWithoutSourceURLKey" : @YES,
    };
    SEL compileSelector = NSSelectorFromString(@"compileModel:options:qos:error:");
    NSArray<NSData*>* dialects = _legacyCloneMLIR ? @[ _cloneMLIR, _legacyCloneMLIR ] : @[ _cloneMLIR ];
    NSError* compileError = nil;
    id compileModel = nil;
    NSString* compiledInput = nil;
    for (NSUInteger dialect = 0; dialect < dialects.count; ++dialect) {
        NSData* candidate = dialects[dialect];
        if (dialect != 0 && ![candidate writeToURL:mlirURL options:NSDataWritingAtomic error:&compileError]) {
            break;
        }
        NSString* compileKey = [NSString stringWithFormat:@"krw-%@-clone-compile-%lu-%@", architecture, (unsigned long)dialect, uuid];
        NSString* constantsKey = [NSString stringWithFormat:@"krw-%@-clone-constants", architecture];
        compileModel = ((id (*)(id, SEL, id, id, id))objc_msgSend)((id)_modelClass, modelSelector, packageURL, compileKey, constantsKey);
        if (!compileModel) {
            compileError = transport_error(@"failed to create compiler-clone model");
            continue;
        }
        compileError = nil;
        BOOL compiled = ((BOOL (*)(id, SEL, id, NSDictionary*, unsigned int, NSError**))objc_msgSend)(_client, compileSelector, compileModel, compileOptions, _qos, &compileError);
        NSDictionary* attributes = safe_value(compileModel, @"modelAttributes");
        id compiledInputObject = attributes[@"CompiledInputSourceFileName"];
        compiledInput = [compiledInputObject isKindOfClass:NSURL.class] ? [(NSURL*)compiledInputObject path] : ([compiledInputObject isKindOfClass:NSString.class] ? compiledInputObject : nil);
        if (compiled && compiledInput.length != 0) {
            _cloneMLIR = candidate;
            _legacyCloneMLIR = nil;
            break;
        }
        compiledInput = nil;
    }
    if (compiledInput.length == 0) {
        [fileManager removeItemAtURL:packageURL error:nil];
        [self fail:compileError.localizedDescription ?: @"ANE compiler did not return a clone path"];
        return nil;
    }
    // The returned path names the cloned compiler input. Load the carrier next
    // to it through the same private connection used by native ANE models.
    NSString* cloneDirectory = [compiledInput stringByDeletingLastPathComponent];
    NSString* clonedCarrierPath = [cloneDirectory stringByAppendingPathComponent:carrierName];
    NSURL* clonedCarrierURL = [NSURL fileURLWithPath:clonedCarrierPath isDirectory:NO];
    NSString* loadKey = [NSString stringWithFormat:@"krw-%@-clone-load-%@", architecture, uuid];
    NSString* constantsKey = [NSString stringWithFormat:@"krw-%@-clone-constants", architecture];
    id model = ((id (*)(id, SEL, id, id, id))objc_msgSend)((id)_modelClass, modelSelector, clonedCarrierURL, loadKey, constantsKey);
    if (!model || ![model respondsToSelector:_handleSelector]) {
        [fileManager removeItemAtURL:packageURL error:nil];
        [self fail:@"failed to construct cloned ANE carrier model"];
        return nil;
    }
    NSDictionary* options = @{
        @"kANEFModelType" : @"kANEFModelPreCompiled",
        @"kANEFPerformanceStatsMask" : @2,
    };
    SEL connectionSelector = NSSelectorFromString(@"connectionForLoadingModel:options:");
    id loadConnection = ((id (*)(id, SEL, id, id))objc_msgSend)(_client, connectionSelector, model, options);
    if (!loadConnection) {
        [fileManager removeItemAtURL:packageURL error:nil];
        [self fail:@"failed to select aned connection for cloned carrier"];
        return nil;
    }
    KRWModelLoadResult* result = [KRWModelLoadResult new];
    // The clone route used to load exactly once. The larger H12 read
    // carrier can be refused with an ANE createProgramInstance resource
    // error while zero-carrier programs are still inside their post-load
    // unload window, so retry the same clone after a short delay.
    for (NSUInteger attempt = 1; attempt <= kLoadRetryLimit; ++attempt) {
        if (direct_load_cloned_model(loadConnection, model, options, _qos, result) || result.exceptionRaised || !is_transient_resource_error(result.loadError) || attempt == kLoadRetryLimit) {
            break;
        }
        usleep(kLoadRetryDelayUS);
    }
    if (result.programHandle != 0) {
        [self scheduleUnload:result model:model options:options data:data url:packageURL];
    } else {
        [fileManager removeItemAtURL:packageURL error:nil];
    }
    return result;
}

- (KRWModelLoadResult*)loadModelData:(NSData*)data operation:(NSString*)operationName {
    if (!data.length || !operationName) {
        [self fail:@"empty model or invalid operation"];
        return nil;
    }
    @synchronized(self) {
        if (!_client) {
            [self fail:@"ANE transport used before target initialization"];
            return nil;
        }
    }
    BOOL slotHeld = NO;
    @try {
        if (![self waitForLoadCapacityWithTimeout:kLoadAdmissionTimeout]) return nil;
        slotHeld = YES;
        @synchronized(self) {
            if (_cloneArchitecture) {
                KRWModelLoadResult* result = [self loadClonedModelData:data operation:operationName];
                if (result.programHandle) slotHeld = NO;
                return result;
            }
            NSString* uuid = NSUUID.UUID.UUIDString;
            NSString* filename = [NSString stringWithFormat:@"%04lu-%@-%@.hwx", (unsigned long)++_sequence, operationName, uuid];
            NSURL* url = [_modelDirectory URLByAppendingPathComponent:filename];
            NSError* writeError = nil;
            if (![data writeToURL:url options:0 error:&writeError]) {
                [self fail:writeError.localizedDescription];
                return nil;
            }
            NSString* key = [NSString stringWithFormat:@"krw-%@", uuid];
            id model = ((id (*)(id, SEL, id, id))objc_msgSend)((id)_modelClass, _modelSelector, url, key);
            if (!model || ![model respondsToSelector:_handleSelector]) {
                [self fail:@"_ANEModel creation failed"];
                return nil;
            }
            uint64_t preHandle = ((uint64_t (*)(id, SEL))objc_msgSend)(model, _handleSelector);
            if (preHandle != 0) {
                [self fail:@"new model has a nonzero handle"];
                return nil;
            }
            NSDictionary* options = @{
                @"kANEFModelType" : @"kANEFModelPreCompiled",
                @"kANEFPerformanceStatsMask" : @2,
            };
            // Retain every object through the private call and the delayed
            // unload. A completed malformed model is unloaded only after its
            // mapped-store visibility window; rejected models are released
            // immediately below.
            NSError* loadError = nil;
            BOOL loaded = NO;
            NSException* caught = nil;
            for (NSUInteger attempt = 1; attempt <= kLoadRetryLimit; ++attempt) {
                loadError = nil;
                caught = nil;
                @try {
                    loaded = ((BOOL (*)(id, SEL, id, id, unsigned int, NSError**))objc_msgSend)(_client, _loadSelector, model, options, _qos, &loadError);
                } @catch (NSException* exception) {
                    caught = exception;
                }
                if (loaded || caught || !is_transient_resource_error(loadError) || attempt == kLoadRetryLimit) {
                    break;
                }
                usleep(kLoadRetryDelayUS);
            }
            KRWModelLoadResult* result = [KRWModelLoadResult new];
            result.loaded = loaded;
            result.exceptionRaised = caught != nil;
            result.loadError = loadError;
            if (!caught) {
                result.programHandle = ((uint64_t (*)(id, SEL))objc_msgSend)(model, _handleSelector);
                result.numInputs = [safe_value(model, @"numInputs") unsignedIntValue];
                result.numOutputs = [safe_value(model, @"numOutputs") unsignedIntValue];
            }
            if (result.programHandle != 0) {
                [self scheduleUnload:result model:model options:options data:data url:url];
                slotHeld = NO;
            } else {
                [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
            }
            return result;
        }
    } @finally {
        if (slotHeld) dispatch_semaphore_signal(_loadSlots);
    }
}

@end
