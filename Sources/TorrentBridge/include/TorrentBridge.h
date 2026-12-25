#import <Foundation/Foundation.h>

// Objective-C face of libtorrent. Everything runs on a private queue: calls never block, and the
// delegate and the completion handlers are always called on the main queue.

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TBState) {
    TBStateCheckingResume, TBStateCheckingFiles, TBStateMetadata, TBStateDownloading, TBStateFinished, TBStateSeeding,
} NS_SWIFT_NAME(EngineState);

typedef NS_ENUM(NSInteger, TBEncryption) { TBEncryptionAllowed, TBEncryptionRequired, TBEncryptionOff } NS_SWIFT_NAME(EngineEncryption);
typedef NS_ENUM(NSInteger, TBProxyKind) { TBProxyKindNone, TBProxyKindSocks5, TBProxyKindHTTP } NS_SWIFT_NAME(EngineProxy);
typedef NS_ENUM(NSInteger, TBQueueMove) { TBQueueMoveTop, TBQueueMoveUp, TBQueueMoveDown, TBQueueMoveBottom } NS_SWIFT_NAME(QueueMove);

NS_SWIFT_NAME(EngineSettings)
@interface TBSettings : NSObject <NSCopying>
@property (nonatomic) NSInteger downloadLimit, uploadLimit;              // bytes per second, 0 = none
@property (nonatomic) NSInteger maxConnections, maxUploads;
@property (nonatomic) NSInteger activeDownloads, activeSeeds;            // -1 = no queue
@property (nonatomic) NSInteger port;
/// Only this network interface is used, e.g. "utun4". Empty: any.
@property (nonatomic, copy) NSString *interfaceName;
@property (nonatomic) BOOL usesPortMapping, usesDHT, usesLocalDiscovery, isAnonymous;
@property (nonatomic) TBEncryption encryption;
@property (nonatomic) TBProxyKind proxyKind;
@property (nonatomic, copy) NSString *proxyHost, *proxyUser, *proxyPassword;
@property (nonatomic) NSInteger proxyPort;
@property (nonatomic, copy) NSString *userAgent;
/// For tests: also finds peers on this very Mac.
@property (nonatomic) BOOL allowsLoopback;
@end

NS_SWIFT_NAME(TorrentStatus) NS_SWIFT_SENDABLE
@interface TBStatus : NSObject
@property (nonatomic, readonly, copy) NSString *identifier, *name, *savePath, *errorMessage, *currentTracker;
@property (nonatomic, readonly) TBState state;
@property (nonatomic, readonly) BOOL isPaused, isAutoManaged, isSequential, isSuperSeeding, hasMetadata, isMoving, isFinished, isPrivate;
@property (nonatomic, readonly) double progress, availability;
@property (nonatomic, readonly) int64_t size, wantedSize, wantedDone, done, downloaded, uploaded;
@property (nonatomic, readonly) NSInteger downloadRate, uploadRate, downloadLimit, uploadLimit;
@property (nonatomic, readonly) NSInteger peers, seeds, swarmPeers, swarmSeeds, queuePosition, pieceCount;
@property (nonatomic, readonly) NSInteger activeSeconds, seedingSeconds, nextAnnounceSeconds;
@property (nonatomic, readonly, nullable) NSDate *added, *completed, *lastActivity;
@end

NS_SWIFT_NAME(TorrentFile) NS_SWIFT_SENDABLE
@interface TBFile : NSObject
@property (nonatomic, readonly) NSInteger index;
/// Path inside the torrent, with its folder.
@property (nonatomic, readonly, copy) NSString *path;
@property (nonatomic, readonly) int64_t size, done;
@property (nonatomic, readonly) NSInteger priority;                      // 0 = not downloaded, 1 low, 4 normal, 7 high
@end

NS_SWIFT_NAME(TorrentPeer) NS_SWIFT_SENDABLE
@interface TBPeer : NSObject
@property (nonatomic, readonly, copy) NSString *address, *client, *connection;
@property (nonatomic, readonly) double progress;
@property (nonatomic, readonly) NSInteger downloadRate, uploadRate;
@property (nonatomic, readonly) int64_t downloaded, uploaded;
@property (nonatomic, readonly) BOOL isSeed, isEncrypted, isIncoming;
@end

NS_SWIFT_NAME(TorrentTracker) NS_SWIFT_SENDABLE
@interface TBTracker : NSObject
@property (nonatomic, readonly, copy) NSString *url, *message;
@property (nonatomic, readonly) NSInteger tier, seeds, peers, fails, nextAnnounceSeconds;
@property (nonatomic, readonly) BOOL isUpdating, isWorking;
@end

/// What a .torrent file or a magnet link says, before anything is added.
NS_SWIFT_NAME(TorrentSource) NS_SWIFT_SENDABLE
@interface TBSource : NSObject
@property (nonatomic, readonly, copy) NSString *identifier, *name, *comment;
@property (nonatomic, readonly) int64_t size;
@property (nonatomic, readonly) NSInteger pieceSize;
@property (nonatomic, readonly) BOOL isMagnet, isPrivate;
@property (nonatomic, readonly, copy) NSArray<TBFile *> *files;
@property (nonatomic, readonly, copy) NSArray<NSString *> *trackers;
@property (nonatomic, readonly, nullable) NSDate *created;
+ (nullable instancetype)sourceWithData:(NSData *)data error:(NSError **)error NS_SWIFT_NAME(init(data:));
+ (nullable instancetype)sourceWithMagnet:(NSString *)link error:(NSError **)error NS_SWIFT_NAME(init(magnet:));
@end

NS_SWIFT_NAME(AddOptions)
@interface TBAddOptions : NSObject
@property (nonatomic, copy) NSString *savePath;
@property (nonatomic) BOOL startsPaused, isSequential, skipsCheck;
/// Fetches the file list and nothing else, until `confirm` is called.
@property (nonatomic) BOOL isDraft;
@property (nonatomic, copy, nullable) NSDictionary<NSNumber *, NSNumber *> *priorities;
@end

NS_SWIFT_NAME(EngineStats) NS_SWIFT_SENDABLE
@interface TBStats : NSObject
@property (nonatomic, readonly) NSInteger downloadRate, uploadRate, dhtNodes, peers;
@property (nonatomic, readonly) int64_t downloaded, uploaded;            // this session
@property (nonatomic, readonly) BOOL isListening, isReachable;
@property (nonatomic, readonly) NSInteger port;
@end

@class TBEngine;

NS_SWIFT_NAME(EngineDelegate) NS_SWIFT_UI_ACTOR
@protocol TBEngineDelegate <NSObject>
- (void)engineDidUpdate:(NSArray<TBStatus *> *)changed stats:(TBStats *)stats;
- (void)engineDidRemove:(NSString *)identifier;
- (void)engineDidFinish:(NSString *)identifier;
- (void)engineDidReceiveMetadata:(NSString *)identifier;
- (void)engineDidMove:(NSString *)identifier error:(nullable NSString *)error;
- (void)engineDidSave:(NSData *)resumeData identifier:(NSString *)identifier;
- (void)engineDidFailListening:(NSString *)message;
@end

NS_SWIFT_NAME(Engine) NS_SWIFT_SENDABLE
@interface TBEngine : NSObject
@property (nonatomic, weak, nullable) id<TBEngineDelegate> delegate;
/// How often the delegate hears about changes.
@property (nonatomic) NSTimeInterval updateInterval;

- (instancetype)initWithSettings:(TBSettings *)settings state:(nullable NSData *)state;
- (instancetype)init NS_UNAVAILABLE;

- (void)applySettings:(TBSettings *)settings NS_SWIFT_NAME(apply(_:));
/// Stops all traffic without touching what each torrent is doing.
- (void)setSuspended:(BOOL)suspended;
/// Blocks address ranges: lines like "1.2.3.0 - 1.2.3.255 , 000 , name" (.dat) or "name:1.2.3.0-1.2.3.255" (.p2p).
- (void)setBlocklist:(nullable NSData *)list completion:(void (NS_SWIFT_UI_ACTOR ^)(NSInteger ranges))completion NS_SWIFT_NAME(setBlocklist(_:completion:));

- (void)add:(TBSource *)source options:(TBAddOptions *)options completion:(void (NS_SWIFT_UI_ACTOR ^)(NSString *_Nullable error))completion;
/// Brings back a torrent saved with `engineDidSave`. `torrentFile` completes resume data from other programs.
- (void)restore:(NSData *)resumeData identifier:(nullable NSString *)identifier torrentFile:(nullable NSData *)torrentFile paused:(BOOL)paused
     completion:(nullable void (NS_SWIFT_UI_ACTOR ^)(NSString *_Nullable identifier, NSString *_Nullable error))completion;
/// Turns a draft into a normal torrent.
- (void)confirm:(NSString *)identifier options:(TBAddOptions *)options NS_SWIFT_NAME(confirm(_:options:));

- (void)pause:(NSArray<NSString *> *)identifiers NS_SWIFT_NAME(pause(_:));
- (void)resume:(NSArray<NSString *> *)identifiers ignoringQueue:(BOOL)forced NS_SWIFT_NAME(resume(_:ignoringQueue:));
- (void)remove:(NSArray<NSString *> *)identifiers deletingFiles:(BOOL)deletingFiles NS_SWIFT_NAME(remove(_:deletingFiles:));
- (void)recheck:(NSArray<NSString *> *)identifiers NS_SWIFT_NAME(recheck(_:));
- (void)reannounce:(NSArray<NSString *> *)identifiers NS_SWIFT_NAME(reannounce(_:));
- (void)moveInQueue:(NSArray<NSString *> *)identifiers to:(TBQueueMove)place NS_SWIFT_NAME(moveInQueue(_:to:));
- (void)setSequential:(BOOL)sequential identifiers:(NSArray<NSString *> *)identifiers NS_SWIFT_NAME(setSequential(_:_:));
- (void)setSuperSeeding:(BOOL)superSeeding identifiers:(NSArray<NSString *> *)identifiers NS_SWIFT_NAME(setSuperSeeding(_:_:));
- (void)setDownloadLimit:(NSInteger)download uploadLimit:(NSInteger)upload identifiers:(NSArray<NSString *> *)identifiers NS_SWIFT_NAME(setLimits(download:upload:_:));
- (void)move:(NSString *)identifier to:(NSString *)path NS_SWIFT_NAME(move(_:to:));
- (void)setPriorities:(NSDictionary<NSNumber *, NSNumber *> *)priorities identifier:(NSString *)identifier NS_SWIFT_NAME(setPriorities(_:_:));
- (void)renameFile:(NSInteger)index to:(NSString *)path identifier:(NSString *)identifier NS_SWIFT_NAME(renameFile(_:to:_:));
- (void)setTrackers:(NSArray<NSArray<NSString *> *> *)tiers identifier:(NSString *)identifier NS_SWIFT_NAME(setTrackers(_:_:));
- (void)addTrackers:(NSArray<NSString *> *)urls identifier:(NSString *)identifier NS_SWIFT_NAME(addTrackers(_:_:));
- (void)connect:(NSString *)identifier toHost:(NSString *)address port:(NSInteger)port NS_SWIFT_NAME(connect(_:host:port:));

- (void)files:(NSString *)identifier completion:(void (NS_SWIFT_UI_ACTOR ^)(NSArray<TBFile *> *files))completion;
- (void)peers:(NSString *)identifier completion:(void (NS_SWIFT_UI_ACTOR ^)(NSArray<TBPeer *> *peers))completion;
- (void)trackers:(NSString *)identifier completion:(void (NS_SWIFT_UI_ACTOR ^)(NSArray<TBTracker *> *trackers))completion;
/// One byte per piece: 0 missing, 1 not wanted, 2 downloading, 3 have.
- (void)pieces:(NSString *)identifier completion:(void (NS_SWIFT_UI_ACTOR ^)(NSData *pieces))completion;
- (void)magnet:(NSString *)identifier completion:(void (NS_SWIFT_UI_ACTOR ^)(NSString *link))completion;
- (void)torrentFile:(NSString *)identifier completion:(void (NS_SWIFT_UI_ACTOR ^)(NSData *_Nullable data))completion;

/// Reads part of a file that may still be downloading: waits for the pieces it needs, and asks for them first.
/// Gives at most one piece, from `offset` on. nil when it cannot be read.
- (void)read:(NSString *)identifier file:(NSInteger)index offset:(int64_t)offset length:(NSInteger)length
  completion:(void (NS_SWIFT_UI_ACTOR ^)(NSData *_Nullable data))completion;
/// Asks first for the pieces a player opens a file with: its start and its end.
- (void)prepareStreaming:(NSString *)identifier file:(NSInteger)index NS_SWIFT_NAME(prepareStreaming(_:file:));

- (void)saveChanged;
/// Saves everything and stops. `completion` receives the state to start the next session with.
- (void)shutdown:(void (NS_SWIFT_UI_ACTOR ^)(NSData *_Nullable state))completion NS_SWIFT_NAME(shutdown(_:));
@end

NS_SWIFT_NAME(TorrentMaker)
@interface TBMaker : NSObject
/// Reads and hashes `path` and gives the .torrent. `progress` and `completion` run on the main queue.
+ (void)makeFrom:(NSString *)path pieceSize:(NSInteger)pieceSize trackers:(NSArray<NSString *> *)trackers webSeeds:(NSArray<NSString *> *)webSeeds
         comment:(NSString *)comment isPrivate:(BOOL)isPrivate
        progress:(void (NS_SWIFT_UI_ACTOR ^)(double fraction))progress completion:(void (NS_SWIFT_UI_ACTOR ^)(NSData *_Nullable data, NSString *_Nullable error))completion;
@end

/// Reads one text value of a bencoded dictionary, for files of other programs.
FOUNDATION_EXPORT NSString *_Nullable TBBencodedString(NSData *data, NSString *key) NS_SWIFT_NAME(bencodedString(_:key:));

NS_ASSUME_NONNULL_END
