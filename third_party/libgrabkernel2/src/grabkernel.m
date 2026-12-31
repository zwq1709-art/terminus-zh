#import "grabkernel.h"

#import <zlib.h>

static NSString* const ZipErrorDomain = @"com.0xjohnny.remotezip";
static const uint64_t ZipMemberLimit = 512ULL << 20;

#define PACKED __attribute__((packed))
typedef struct PACKED {
    uint32_t signature;
    uint16_t disk, directoryDisk, diskRecords, records;
    uint32_t directorySize, directoryOffset;
    uint16_t commentLength;
} ZipEnd;
typedef struct PACKED {
    uint32_t signature, directoryDisk;
    uint64_t endOffset;
    uint32_t diskCount;
} Zip64Locator;
typedef struct PACKED {
    uint32_t signature;
    uint64_t recordSize;
    uint16_t madeBy, needed;
    uint32_t disk, directoryDisk;
    uint64_t diskRecords, records, directorySize, directoryOffset;
} Zip64End;
typedef struct PACKED {
    uint32_t signature;
    uint16_t madeBy, needed, flags, method, time, date;
    uint32_t crc, compressedSize, uncompressedSize;
    uint16_t nameLength, extraLength, commentLength, disk, internalAttributes;
    uint32_t externalAttributes, localOffset;
} ZipCentral;
typedef struct PACKED {
    uint32_t signature;
    uint16_t needed, flags, method, time, date;
    uint32_t crc, compressedSize, uncompressedSize;
    uint16_t nameLength, extraLength;
} ZipLocal;
typedef struct {
    uint64_t compressedSize, uncompressedSize, localOffset;
    uint32_t crc;
    uint16_t method;
} ZipEntry;

_Static_assert(sizeof(ZipEnd) == 22 && sizeof(Zip64End) == 56 && sizeof(ZipCentral) == 46 && sizeof(ZipLocal) == 30, "ZIP record sizes");

enum {
    ZipEndSignature = 0x06054b50,
    Zip64LocatorSignature = 0x07064b50,
    Zip64EndSignature = 0x06064b50,
    ZipCentralSignature = 0x02014b50,
    ZipLocalSignature = 0x04034b50,
};

static void ZipError(NSError** error, NSString* format, ...) NS_FORMAT_FUNCTION(2, 3);
static void ZipError(NSError** error, NSString* format, ...) {
    if (!error) return;
    va_list arguments;
    va_start(arguments, format);
    NSString* message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    *error = [NSError errorWithDomain:ZipErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey : message}];
}

static BOOL Add(uint64_t a, uint64_t b, uint64_t* result) {
    return !__builtin_add_overflow(a, b, result);
}

static BOOL Read64(const uint8_t** cursor, const uint8_t* end, uint64_t* value) {
    if ((size_t)(end - *cursor) < sizeof(*value)) return NO;
    memcpy(value, *cursor, sizeof(*value));
    *cursor += sizeof(*value);
    return YES;
}

static NSData* Request(NSURLSession* session, NSURLRequest* request, NSTimeInterval timeout, NSHTTPURLResponse** response, NSError** error) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSData* data;
    __block NSHTTPURLResponse* http;
    __block NSError* failure;
    NSURLSessionDataTask* task = [session dataTaskWithRequest:request
                                           completionHandler:^(NSData* body, NSURLResponse* reply, NSError* requestError) {
                                             data = body;
                                             http = [reply isKindOfClass:NSHTTPURLResponse.class] ? (id)reply : nil;
                                             failure = requestError;
                                             dispatch_semaphore_signal(done);
                                           }];
    [task resume];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)))) {
        [task cancel];
        failure = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];
    }
    if (response) *response = http;
    if (error) *error = failure;
    return failure ? nil : data;
}

@interface RemoteZip : NSObject
@property(nonatomic, strong) NSURL* url;
@property(nonatomic, strong) NSURLSession* session;
@property(nonatomic) uint64_t size;
@property(nonatomic, strong) NSData* directory;
@property(nonatomic) uint64_t recordCount;
- (instancetype)initWithURL:(NSURL*)url error:(NSError**)error;
- (NSData*)file:(NSString*)path error:(NSError**)error;
@end

@implementation RemoteZip

- (NSData*)rangeAt:(uint64_t)offset size:(uint64_t)size error:(NSError**)error {
    uint64_t end = 0;
    if (size > NSUIntegerMax || !Add(offset, size, &end) || end > self.size) {
        ZipError(error, @"ZIP range is outside the archive");
        return nil;
    }
    if (!size) return NSData.data;
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:self.url];
    [request setValue:[NSString stringWithFormat:@"bytes=%llu-%llu", offset, end - 1] forHTTPHeaderField:@"Range"];
    NSHTTPURLResponse* response = nil;
    NSData* data = Request(self.session, request, 185, &response, error);
    if (!data || response.statusCode != 206 || data.length != size) {
        if (data) ZipError(error, @"server returned an invalid ZIP range");
        return nil;
    }
    return data;
}

- (instancetype)initWithURL:(NSURL*)url error:(NSError**)error {
    if (!(self = [super init])) return nil;
    self.url = url;
    NSURLSessionConfiguration* configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.timeoutIntervalForRequest = 60;
    configuration.timeoutIntervalForResource = 180;
    self.session = [NSURLSession sessionWithConfiguration:configuration];
    NSMutableURLRequest* head = [NSMutableURLRequest requestWithURL:url];
    head.HTTPMethod = @"HEAD";
    NSHTTPURLResponse* response = nil;
    if (!Request(self.session, head, 185, &response, error) || response.statusCode / 100 != 2 || response.expectedContentLength <= 0) {
        if (error && !*error) ZipError(error, @"remote ZIP size is unavailable");
        return nil;
    }
    self.size = (uint64_t)response.expectedContentLength;
    uint64_t tailSize = MIN(self.size, UINT64_C(65557));
    NSData* tail = [self rangeAt:self.size - tailSize size:tailSize error:error];
    if (!tail) return nil;
    ZipEnd end = {0};
    NSInteger endIndex = -1;
    for (NSInteger i = (NSInteger)tail.length - (NSInteger)sizeof(end); i >= 0; --i) {
        memcpy(&end, (const uint8_t*)tail.bytes + i, sizeof(end));
        if (end.signature == ZipEndSignature && (NSUInteger)i + sizeof(end) + end.commentLength == tail.length) {
            endIndex = i;
            break;
        }
    }
    if (endIndex < 0 || end.disk || end.directoryDisk || end.diskRecords != end.records) {
        ZipError(error, @"ZIP end record is invalid");
        return nil;
    }
    uint64_t count = end.records, directorySize = end.directorySize, directoryOffset = end.directoryOffset;
    if (endIndex >= (NSInteger)sizeof(Zip64Locator)) {
        Zip64Locator locator = {0};
        memcpy(&locator, (const uint8_t*)tail.bytes + endIndex - sizeof(locator), sizeof(locator));
        if (locator.signature == Zip64LocatorSignature) {
            NSData* data = [self rangeAt:locator.endOffset size:sizeof(Zip64End) error:error];
            Zip64End end64 = {0};
            if (data) memcpy(&end64, data.bytes, sizeof(end64));
            if (!data || end64.signature != Zip64EndSignature || end64.recordSize < 44 || locator.diskCount != 1 || end64.disk || end64.directoryDisk || end64.diskRecords != end64.records) {
                ZipError(error, @"ZIP64 end record is invalid");
                return nil;
            }
            count = end64.records;
            directorySize = end64.directorySize;
            directoryOffset = end64.directoryOffset;
        }
    }
    uint64_t directoryEnd = 0, minimum = 0;
    if (count > NSUIntegerMax || __builtin_mul_overflow(count, (uint64_t)sizeof(ZipCentral), &minimum) || minimum > directorySize || !Add(directoryOffset, directorySize, &directoryEnd) ||
        directoryEnd > self.size) {
        ZipError(error, @"ZIP central directory is outside the archive");
        return nil;
    }
    self.directory = [self rangeAt:directoryOffset size:directorySize error:error];
    self.recordCount = count;
    return self.directory ? self : nil;
}

- (BOOL)entryForPath:(NSString*)path result:(ZipEntry*)result error:(NSError**)error {
    NSData* wanted = [path dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t* bytes = self.directory.bytes;
    NSUInteger cursor = 0;
    for (uint64_t index = 0; index < self.recordCount; ++index) {
        if (self.directory.length - cursor < sizeof(ZipCentral)) break;
        ZipCentral file = {0};
        memcpy(&file, bytes + cursor, sizeof(file));
        uint64_t recordSize = sizeof(file);
        if (file.signature != ZipCentralSignature || !Add(recordSize, file.nameLength, &recordSize) || !Add(recordSize, file.extraLength, &recordSize) ||
            !Add(recordSize, file.commentLength, &recordSize) || recordSize > self.directory.length - cursor) {
            ZipError(error, @"ZIP central directory is malformed");
            return NO;
        }
        if (file.nameLength == wanted.length && !memcmp(bytes + cursor + sizeof(file), wanted.bytes, wanted.length)) {
            ZipEntry entry = {file.compressedSize, file.uncompressedSize, file.localOffset, file.crc, file.method};
            uint32_t disk = file.disk;
            BOOL needs64 = entry.compressedSize == UINT32_MAX || entry.uncompressedSize == UINT32_MAX || entry.localOffset == UINT32_MAX || disk == UINT16_MAX;
            const uint8_t* extra = bytes + cursor + sizeof(file) + file.nameLength;
            const uint8_t* extraEnd = extra + file.extraLength;
            BOOL found64 = NO;
            while (needs64 && extraEnd - extra >= 4) {
                uint16_t identifier = 0, length = 0;
                memcpy(&identifier, extra, 2);
                memcpy(&length, extra + 2, 2);
                extra += 4;
                if (length > extraEnd - extra) break;
                if (identifier == 1) {
                    const uint8_t* fieldEnd = extra + length;
                    found64 = (entry.uncompressedSize != UINT32_MAX || Read64(&extra, fieldEnd, &entry.uncompressedSize)) &&
                              (entry.compressedSize != UINT32_MAX || Read64(&extra, fieldEnd, &entry.compressedSize)) &&
                              (entry.localOffset != UINT32_MAX || Read64(&extra, fieldEnd, &entry.localOffset));
                    if (found64 && disk == UINT16_MAX && fieldEnd - extra >= 4) memcpy(&disk, extra, 4);
                    break;
                }
                extra += length;
            }
            if ((needs64 && !found64) || disk || (file.flags & 1) || (file.method != 0 && file.method != 8)) {
                ZipError(error, @"ZIP member %@ uses an unsupported format", path);
                return NO;
            }
            *result = entry;
            return YES;
        }
        cursor += (NSUInteger)recordSize;
    }
    ZipError(error, @"ZIP member %@ is missing", path);
    return NO;
}

- (NSData*)file:(NSString*)path error:(NSError**)error {
    ZipEntry entry = {0};
    if (![self entryForPath:path result:&entry error:error]) return nil;
    if (entry.compressedSize > ZipMemberLimit || entry.uncompressedSize > ZipMemberLimit) {
        ZipError(error, @"ZIP member exceeds 512 MiB");
        return nil;
    }
    NSData* headerData = [self rangeAt:entry.localOffset size:sizeof(ZipLocal) error:error];
    ZipLocal local = {0};
    if (headerData) memcpy(&local, headerData.bytes, sizeof(local));
    uint64_t dataOffset = entry.localOffset;
    if (!headerData || local.signature != ZipLocalSignature || local.method != entry.method || !Add(dataOffset, sizeof(local), &dataOffset) || !Add(dataOffset, local.nameLength, &dataOffset) ||
        !Add(dataOffset, local.extraLength, &dataOffset)) {
        ZipError(error, @"ZIP local record is invalid");
        return nil;
    }
    NSData* compressed = [self rangeAt:dataOffset size:entry.compressedSize error:error];
    if (!compressed) return nil;
    NSData* output = compressed;
    if (entry.method == 0 && entry.compressedSize != entry.uncompressedSize) {
        ZipError(error, @"stored ZIP member has unequal sizes");
        return nil;
    }
    if (entry.method == 8) {
        NSMutableData* inflated = [NSMutableData dataWithLength:(NSUInteger)entry.uncompressedSize];
        z_stream stream = {.next_in = (Bytef*)compressed.bytes, .avail_in = (uInt)compressed.length, .next_out = inflated.mutableBytes, .avail_out = (uInt)inflated.length};
        int status = inflateInit2(&stream, -MAX_WBITS);
        if (status == Z_OK) status = inflate(&stream, Z_FINISH);
        inflateEnd(&stream);
        if (status != Z_STREAM_END || stream.total_out != entry.uncompressedSize) {
            ZipError(error, @"ZIP decompression failed (%d)", status);
            return nil;
        }
        output = inflated;
    }
    if ((uint32_t)crc32(0, output.bytes, (uInt)output.length) != entry.crc) {
        ZipError(error, @"ZIP member checksum mismatch");
        return nil;
    }
    return output;
}

- (void)dealloc {
    [self.session invalidateAndCancel];
}

@end

static NSData* Fetch(NSURL* url, NSError** error) {
    NSURLSessionConfiguration* configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.timeoutIntervalForResource = 90;
    NSURLSession* session = [NSURLSession sessionWithConfiguration:configuration];
    NSHTTPURLResponse* response = nil;
    NSData* result = Request(session, [NSURLRequest requestWithURL:url], 95, &response, error);
    if (result && response.statusCode / 100 != 2) {
        if (error) *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadServerResponse userInfo:nil];
        result = nil;
    }
    [session finishTasksAndInvalidate];
    return result;
}

static NSURL* FirmwareURL(NSString* build, NSString* machine, NSError** error) {
    NSURL* endpoint = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.ipsw.me/v4/device/%@?type=ipsw", machine]];
    NSData* data = Fetch(endpoint, error);
    NSDictionary* response = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:error] : nil;
    for (NSDictionary* firmware in response[@"firmwares"]) {
        if (![firmware[@"buildid"] isEqualToString:build]) continue;
        NSURL* url = [NSURL URLWithString:firmware[@"url"]];
        BOOL apple = [url.host isEqualToString:@"apple.com"] || [url.host hasSuffix:@".apple.com"] || [url.host isEqualToString:@"cdn-apple.com"] || [url.host hasSuffix:@".cdn-apple.com"];
        if ([url.scheme isEqualToString:@"https"] && apple) return url;
    }
    return nil;
}

static bool Fail(NSString* message) {
    NSLog(@"kernelcache download failed: %@", message);
    return false;
}

bool grab_kernelcache_for(NSString* build, NSString* machine, NSString* board, NSString* outputPath) {
    if (!build.length || !machine.length || !board.length || !outputPath.length) return Fail(@"missing input");
    NSError* error = nil;
    NSURL* firmware = FirmwareURL(build, machine, &error);
    RemoteZip* archive = firmware ? [[RemoteZip alloc] initWithURL:firmware error:&error] : nil;
    if (!archive) return Fail(error.localizedDescription ?: @"exact IPSW is unavailable");
    NSData* manifestData = [archive file:@"BuildManifest.plist" error:&error];
    NSDictionary* manifest = manifestData ? [NSPropertyListSerialization propertyListWithData:manifestData options:0 format:NULL error:&error] : nil;
    NSString* kernelPath = nil;
    for (NSDictionary* identity in manifest[@"BuildIdentities"]) {
        NSDictionary* info = identity[@"Info"];
        if (![info[@"Variant"] hasPrefix:@"Research"] && [info[@"DeviceClass"] isEqualToString:board.lowercaseString]) {
            kernelPath = identity[@"Manifest"][@"KernelCache"][@"Info"][@"Path"];
            if (kernelPath.length) break;
        }
    }
    if (!kernelPath.length) return Fail(error.localizedDescription ?: @"board is absent from BuildManifest");
    NSData* kernel = [archive file:kernelPath error:&error];
    if (!kernel) return Fail(error.localizedDescription ?: @"kernelcache download failed");
    NSString* directory = outputPath.stringByDeletingLastPathComponent;
    if (![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:&error] || ![kernel writeToFile:outputPath options:NSDataWritingAtomic error:&error]) {
        return Fail(error.localizedDescription ?: @"kernelcache write failed");
    }
    return true;
}
