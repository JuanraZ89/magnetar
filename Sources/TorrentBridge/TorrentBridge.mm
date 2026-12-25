#import "TorrentBridge.h"

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/announce_entry.hpp>
#include <libtorrent/bdecode.hpp>
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/file_storage.hpp>
#include <libtorrent/fingerprint.hpp>
#include <libtorrent/ip_filter.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/peer_info.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/session_stats.hpp>
#include <libtorrent/torrent_flags.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/write_resume_data.hpp>

#include <map>
#include <memory>
#include <unordered_map>
#include <vector>

// MARK: - Helpers

static NSString *text(char const *bytes, size_t length) {
    NSString *string = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    return string ?: [[NSString alloc] initWithBytes:bytes length:length encoding:NSISOLatin1StringEncoding] ?: @"";
}
static NSString *text(std::string const &value) { return text(value.data(), value.size()); }
static std::string plain(NSString *value) { return value.length ? std::string(value.UTF8String) : std::string(); }
static NSData *bytes(std::vector<char> const &buffer) { return [NSData dataWithBytes:buffer.data() length:buffer.size()]; }
static lt::span<char const> view(NSData *data) { return {static_cast<char const *>(data.bytes), static_cast<std::ptrdiff_t>(data.length)}; }
static NSDate *date(std::time_t value) { return value > 0 ? [NSDate dateWithTimeIntervalSince1970:value] : nil; }

static NSString *hexString(char const *bytes, int length) {
    NSMutableString *out = [NSMutableString stringWithCapacity:length * 2];
    for (int i = 0; i < length; i++) [out appendFormat:@"%02x", static_cast<unsigned char>(bytes[i])];
    return out;
}

/// The v1 hash when there is one, which is what the world uses to name torrents.
static NSString *identifierOf(lt::info_hash_t const &hashes) {
    return hashes.has_v1() ? hexString(hashes.v1.data(), 20) : hexString(hashes.v2.data(), 20);
}

static NSError *failure(lt::error_code const &code) {
    return [NSError errorWithDomain:@"TorrentBridge" code:code.value() userInfo:@{NSLocalizedDescriptionKey: text(code.message())}];
}

static NSString *addressText(lt::tcp::endpoint const &endpoint) {
    std::string const address = endpoint.address().to_string();
    return [NSString stringWithFormat:endpoint.address().is_v6() ? @"[%@]:%d" : @"%@:%d", text(address), endpoint.port()];
}

static BOOL containsParentFolder(std::string const &path) {
    for (NSString *part in [text(path) componentsSeparatedByString:@"/"]) if ([part isEqualToString:@".."]) return YES;
    return NO;
}

// MARK: - Values

@implementation TBSettings
- (instancetype)init {
    if ((self = [super init])) {
        _maxConnections = 500;
        _maxUploads = 0;
        _activeDownloads = 5;
        _activeSeeds = 10;
        _port = 6881;
        _interfaceName = _proxyHost = _proxyUser = _proxyPassword = @"";
        _userAgent = @"Magnetar/1.0";
        _usesPortMapping = _usesDHT = _usesLocalDiscovery = YES;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    TBSettings *copy = [TBSettings new];
    for (NSString *key in @[@"downloadLimit", @"uploadLimit", @"maxConnections", @"maxUploads", @"activeDownloads", @"activeSeeds", @"port", @"interfaceName",
                            @"usesPortMapping", @"usesDHT", @"usesLocalDiscovery", @"isAnonymous", @"encryption", @"proxyKind", @"proxyHost", @"proxyUser",
                            @"proxyPassword", @"proxyPort", @"userAgent", @"allowsLoopback"]) [copy setValue:[self valueForKey:key] forKey:key];
    return copy;
}
@end

static lt::settings_pack packFrom(TBSettings *settings) {
    using pack_t = lt::settings_pack;
    pack_t pack;
    pack.set_str(pack_t::user_agent, plain(settings.userAgent));
    pack.set_str(pack_t::peer_fingerprint, lt::generate_fingerprint("MZ", 1, 0, 0, 0));
    pack.set_int(pack_t::alert_mask, lt::alert_category::error | lt::alert_category::storage | lt::alert_category::status | lt::alert_category::port_mapping);
    pack.set_int(pack_t::alert_queue_size, 20000);

    pack.set_int(pack_t::download_rate_limit, static_cast<int>(settings.downloadLimit));
    pack.set_int(pack_t::upload_rate_limit, static_cast<int>(settings.uploadLimit));
    pack.set_int(pack_t::connections_limit, static_cast<int>(MAX(settings.maxConnections, 10)));
    pack.set_int(pack_t::unchoke_slots_limit, settings.maxUploads > 0 ? static_cast<int>(settings.maxUploads) : -1);
    pack.set_int(pack_t::connection_speed, 60);

    pack.set_int(pack_t::active_downloads, static_cast<int>(settings.activeDownloads));
    pack.set_int(pack_t::active_seeds, static_cast<int>(settings.activeSeeds));
    pack.set_int(pack_t::active_limit, settings.activeDownloads < 0 || settings.activeSeeds < 0 ? 100000 : static_cast<int>(settings.activeDownloads + settings.activeSeeds) + 20);
    pack.set_int(pack_t::active_tracker_limit, 2000);
    pack.set_int(pack_t::active_dht_limit, 600);
    pack.set_int(pack_t::active_lsd_limit, 200);
    pack.set_bool(pack_t::dont_count_slow_torrents, true);
    pack.set_bool(pack_t::announce_to_all_tiers, true);
    pack.set_int(pack_t::stop_tracker_timeout, 2);

    // With an interface chosen, both listening and going out are tied to it: when it goes away, nothing leaks through another one.
    std::string const port = std::to_string(settings.port), interface = plain(settings.interfaceName);
    pack.set_str(pack_t::listen_interfaces, settings.allowsLoopback ? "127.0.0.1:" + port : interface.empty() ? "0.0.0.0:" + port + ",[::]:" + port : interface + ":" + port);
    pack.set_str(pack_t::outgoing_interfaces, interface);
    pack.set_bool(pack_t::allow_multiple_connections_per_ip, settings.allowsLoopback);

    pack.set_bool(pack_t::enable_upnp, settings.usesPortMapping);
    pack.set_bool(pack_t::enable_natpmp, settings.usesPortMapping);
    pack.set_bool(pack_t::enable_dht, settings.usesDHT);
    pack.set_bool(pack_t::enable_lsd, settings.usesLocalDiscovery);
    pack.set_bool(pack_t::anonymous_mode, settings.isAnonymous);

    int const policy = settings.encryption == TBEncryptionRequired ? pack_t::pe_forced : settings.encryption == TBEncryptionOff ? pack_t::pe_disabled : pack_t::pe_enabled;
    pack.set_int(pack_t::out_enc_policy, policy);
    pack.set_int(pack_t::in_enc_policy, policy);
    pack.set_int(pack_t::allowed_enc_level, pack_t::pe_both);

    BOOL const hasUser = settings.proxyUser.length > 0;
    int proxy = pack_t::none;
    if (settings.proxyKind == TBProxyKindSocks5) proxy = hasUser ? pack_t::socks5_pw : pack_t::socks5;
    if (settings.proxyKind == TBProxyKindHTTP) proxy = hasUser ? pack_t::http_pw : pack_t::http;
    pack.set_int(pack_t::proxy_type, proxy);
    pack.set_str(pack_t::proxy_hostname, plain(settings.proxyHost));
    pack.set_int(pack_t::proxy_port, static_cast<int>(settings.proxyPort));
    pack.set_str(pack_t::proxy_username, plain(settings.proxyUser));
    pack.set_str(pack_t::proxy_password, plain(settings.proxyPassword));
    pack.set_bool(pack_t::proxy_hostnames, true);
    pack.set_bool(pack_t::proxy_peer_connections, true);
    pack.set_bool(pack_t::proxy_tracker_connections, true);
    return pack;
}

@implementation TBStatus
- (instancetype)initWithStatus:(lt::torrent_status const &)status identifier:(NSString *)identifier {
    if ((self = [super init])) {
        _identifier = identifier;
        _name = text(status.name);
        _savePath = text(status.save_path);
        _currentTracker = text(status.current_tracker);
        _errorMessage = status.errc ? text(status.errc.message()) : @"";
        switch (status.state) {
            case lt::torrent_status::checking_files: _state = TBStateCheckingFiles; break;
            case lt::torrent_status::downloading_metadata: _state = TBStateMetadata; break;
            case lt::torrent_status::downloading: _state = TBStateDownloading; break;
            case lt::torrent_status::finished: _state = TBStateFinished; break;
            case lt::torrent_status::seeding: _state = TBStateSeeding; break;
            default: _state = TBStateCheckingResume;
        }
        _isPaused = bool(status.flags & lt::torrent_flags::paused);
        _isAutoManaged = bool(status.flags & lt::torrent_flags::auto_managed);
        _isSequential = bool(status.flags & lt::torrent_flags::sequential_download);
        _isSuperSeeding = bool(status.flags & lt::torrent_flags::super_seeding);
        _hasMetadata = status.has_metadata;
        _isMoving = status.moving_storage;
        _isFinished = status.is_finished;
        _progress = status.progress_ppm / 1e6;
        _availability = status.distributed_copies;
        _wantedSize = status.total_wanted;
        _wantedDone = status.total_wanted_done;
        _done = status.total_done;
        _size = status.total;
        if (auto info = status.torrent_file.lock()) {
            _size = info->total_size();
            _isPrivate = info->priv();
            _pieceCount = info->num_pieces();
        }
        _downloaded = status.all_time_download;
        _uploaded = status.all_time_upload;
        _downloadRate = status.download_payload_rate;
        _uploadRate = status.upload_payload_rate;
        _downloadLimit = MAX(status.download_limit, 0);
        _uploadLimit = MAX(status.upload_limit, 0);
        _peers = status.num_peers;
        _seeds = status.num_seeds;
        _swarmSeeds = status.num_complete;
        _swarmPeers = status.num_incomplete;
        _queuePosition = static_cast<int>(status.queue_position);
        _activeSeconds = status.active_duration.count();
        _seedingSeconds = status.seeding_duration.count();
        _nextAnnounceSeconds = lt::total_seconds(status.next_announce);
        _added = date(status.added_time);
        _completed = date(status.completed_time);
        auto const last = std::max(status.last_download, status.last_upload);
        if (last.time_since_epoch().count() > 0) _lastActivity = [NSDate dateWithTimeIntervalSinceNow:-double(lt::total_seconds(lt::clock_type::now() - last))];
    }
    return self;
}
@end

@implementation TBFile
- (instancetype)initWithIndex:(NSInteger)index path:(NSString *)path size:(int64_t)size done:(int64_t)done priority:(NSInteger)priority {
    if ((self = [super init])) {
        _index = index;
        _path = path;
        _size = size;
        _done = done;
        _priority = priority;
    }
    return self;
}
@end

@implementation TBPeer
- (instancetype)initWithPeer:(lt::peer_info const &)peer {
    if ((self = [super init])) {
        _address = addressText(peer.remote_endpoint());
        _client = text(peer.client);
        _progress = peer.progress_ppm / 1e6;
        _downloadRate = peer.payload_down_speed;
        _uploadRate = peer.payload_up_speed;
        _downloaded = peer.total_download;
        _uploaded = peer.total_upload;
        _isSeed = bool(peer.flags & lt::peer_info::seed);
        _isEncrypted = bool(peer.flags & (lt::peer_info::rc4_encrypted | lt::peer_info::plaintext_encrypted | lt::peer_info::ssl_socket));
        _isIncoming = !(peer.flags & lt::peer_info::outgoing_connection);
        _connection = peer.connection_type == lt::peer_info::standard_bittorrent ? (peer.flags & lt::peer_info::utp_socket ? @"µTP" : @"TCP") : @"Web";
    }
    return self;
}
@end

@implementation TBTracker
- (instancetype)initWithEntry:(lt::announce_entry const &)entry {
    if ((self = [super init])) {
        _url = text(entry.url);
        _tier = entry.tier;
        _seeds = _peers = -1;
        _message = @"";
        NSInteger next = NSIntegerMax, fails = NSIntegerMax;
        auto const now = lt::clock_type::now();
        for (auto const &endpoint : entry.endpoints) for (auto const version : {lt::protocol_version::V1, lt::protocol_version::V2}) {
            auto const &announce = endpoint.info_hashes[version];
            _seeds = MAX(_seeds, announce.scrape_complete);
            _peers = MAX(_peers, announce.scrape_incomplete);
            _isUpdating = _isUpdating || announce.updating;
            if (announce.start_sent || announce.fails > 0) fails = MIN(fails, NSInteger(announce.fails));
            if (!announce.message.empty()) _message = text(announce.message);
            else if (announce.last_error && _message.length == 0) _message = text(announce.last_error.message());
            NSInteger const seconds = lt::total_seconds(lt::time_point(announce.next_announce) - now);
            if (seconds > 0) next = MIN(next, seconds);
        }
        _fails = fails == NSIntegerMax ? 0 : fails;
        _isWorking = entry.verified && _fails == 0;
        _nextAnnounceSeconds = next == NSIntegerMax ? 0 : next;
    }
    return self;
}
@end

@implementation TBStats
- (instancetype)initWithDown:(NSInteger)down up:(NSInteger)up nodes:(NSInteger)nodes peers:(NSInteger)peers downloaded:(int64_t)downloaded uploaded:(int64_t)uploaded
                   listening:(BOOL)listening reachable:(BOOL)reachable port:(NSInteger)port {
    if ((self = [super init])) {
        _downloadRate = down;
        _uploadRate = up;
        _dhtNodes = nodes;
        _peers = peers;
        _downloaded = downloaded;
        _uploaded = uploaded;
        _isListening = listening;
        _isReachable = reachable;
        _port = port;
    }
    return self;
}
@end

@implementation TBAddOptions
- (instancetype)init {
    if ((self = [super init])) _savePath = NSTemporaryDirectory();
    return self;
}
@end

static NSArray<TBFile *> *filesOf(lt::file_storage const &layout, lt::renamed_files const &names, std::vector<std::int64_t> const &progress, std::vector<lt::download_priority_t> const &priorities) {
    NSMutableArray *files = [NSMutableArray arrayWithCapacity:layout.num_files()];
    for (auto const index : layout.file_range()) {
        if (layout.pad_file_at(index)) continue;
        auto const place = static_cast<std::size_t>(static_cast<int>(index));
        [files addObject:[[TBFile alloc] initWithIndex:static_cast<int>(index) path:text(names.file_path(layout, index)) size:layout.file_size(index)
                                                  done:place < progress.size() ? progress[place] : 0
                                              priority:place < priorities.size() ? static_cast<std::uint8_t>(priorities[place]) : 4]];
    }
    return files;
}

@implementation TBSource {
    @public lt::add_torrent_params _params;
}

- (instancetype)initWithParams:(lt::add_torrent_params)params magnet:(BOOL)magnet {
    if ((self = [super init])) {
        _params = std::move(params);
        _isMagnet = magnet;
        _identifier = identifierOf(_params.ti ? _params.ti->info_hashes() : _params.info_hashes);
        _comment = text(_params.comment);
        _created = date(_params.creation_date);
        _files = @[];
        if (_params.ti) {
            _name = text(_params.ti->name());
            _size = _params.ti->total_size();
            _pieceSize = _params.ti->piece_length();
            _isPrivate = _params.ti->priv();
            lt::renamed_files names;
            names.import_filenames(_params.ti->layout(), _params.renamed_files);
            _files = filesOf(_params.ti->layout(), names, {}, {});
        } else {
            _name = text(_params.name);
        }
        NSMutableArray *trackers = [NSMutableArray array];
        for (auto const &tracker : _params.trackers) [trackers addObject:text(tracker)];
        _trackers = trackers;
    }
    return self;
}

+ (instancetype)sourceWithData:(NSData *)data error:(NSError **)error {
    lt::error_code code;
    lt::add_torrent_params params = lt::load_torrent_buffer(view(data), code, {});
    if (!code && !params.ti) code = lt::errors::torrent_missing_info;
    if (code) {
        if (error) *error = failure(code);
        return nil;
    }
    return [[self alloc] initWithParams:std::move(params) magnet:NO];
}

+ (instancetype)sourceWithMagnet:(NSString *)link error:(NSError **)error {
    lt::error_code code;
    lt::add_torrent_params params = lt::parse_magnet_uri(plain(link), code);
    if (code) {
        if (error) *error = failure(code);
        return nil;
    }
    return [[self alloc] initWithParams:std::move(params) magnet:YES];
}
@end

// MARK: - Engine

namespace {
struct Reader {
    int start, length;
    void (^completion)(NSData *);
};
struct Torrent {
    lt::torrent_handle handle;
    NSString *identifier;
    std::map<int, std::vector<Reader>> readers;   // by piece
    bool isDraft = false;
};
}

@implementation TBEngine {
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
    std::unique_ptr<lt::session> _session;
    std::unordered_map<std::string, Torrent> _torrents;
    std::unordered_map<std::uint32_t, std::string> _keys;
    NSMutableDictionary<NSString *, TBStatus *> *_changed;
    BOOL _allowsLoopback;

    int _receivedMetric, _sentMetric, _nodesMetric, _peersMetric, _incomingMetric;
    int64_t _lastReceived, _lastSent;
    CFAbsoluteTime _lastStats, _lastSave;

    int _pendingSaves;
    void (^_onSaved)(void);
}

- (instancetype)initWithSettings:(TBSettings *)settings state:(NSData *)state {
    if ((self = [super init])) {
        // OpenSSL looks for certificates where it was built; macOS keeps a copy of its own here.
        setenv("SSL_CERT_FILE", "/etc/ssl/cert.pem", 0);
        _queue = dispatch_queue_create("magnetar.engine", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        _changed = [NSMutableDictionary dictionary];
        _updateInterval = 1;
        _receivedMetric = lt::find_metric_idx("net.recv_payload_bytes");
        _sentMetric = lt::find_metric_idx("net.sent_payload_bytes");
        _nodesMetric = lt::find_metric_idx("dht.dht_nodes");
        _peersMetric = lt::find_metric_idx("peer.num_peers_connected");
        _incomingMetric = lt::find_metric_idx("net.has_incoming_connections");
        _allowsLoopback = settings.allowsLoopback;
        TBSettings *copy = [settings copy];
        dispatch_async(_queue, ^{
            lt::session_params params;
            if (state) {
                try { params = lt::read_session_params(view(state), lt::session_handle::save_dht_state); } catch (std::exception const &) {}
            }
            params.settings = packFrom(copy);
            self->_session = std::make_unique<lt::session>(std::move(params));
            __weak TBEngine *weak = self;
            self->_session->set_alert_notify([weak] {
                TBEngine *engine = weak;
                if (engine) dispatch_async(engine->_queue, ^{ [engine readAlerts]; });
            });
            [self schedule:1];
        });
    }
    return self;
}

- (void)setUpdateInterval:(NSTimeInterval)interval {
    _updateInterval = interval;
    dispatch_async(_queue, ^{ [self schedule:interval]; });
}

- (void)schedule:(NSTimeInterval)interval {
    if (_timer) dispatch_source_cancel(_timer);
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 0), interval * NSEC_PER_SEC, interval * NSEC_PER_SEC / 10);
    __weak TBEngine *weak = self;
    dispatch_source_set_event_handler(_timer, ^{
        [weak tick];
        [weak savePeriodically];
    });
    dispatch_resume(_timer);
}

- (void)tick {
    if (!_session) return;
    _session->post_torrent_updates(lt::torrent_handle::query_distributed_copies | lt::torrent_handle::query_accurate_download_counters | lt::torrent_handle::query_name
                                   | lt::torrent_handle::query_save_path | lt::torrent_handle::query_torrent_file);
    _session->post_session_stats();
}

- (void)savePeriodically {
    CFAbsoluteTime const now = CFAbsoluteTimeGetCurrent();
    if (now - _lastSave < 60) return;
    _lastSave = now;
    [self saveModified];
}

- (void)saveModified {
    for (auto &[key, torrent] : _torrents) if (!torrent.isDraft) [self save:torrent.handle onlyIfModified:YES];
}

- (void)save:(lt::torrent_handle const &)handle onlyIfModified:(BOOL)modified {
    if (!handle.is_valid()) return;
    try {
        handle.save_resume_data(modified ? lt::torrent_handle::save_info_dict | lt::torrent_handle::only_if_modified : lt::torrent_handle::save_info_dict);
        _pendingSaves++;
    } catch (std::exception const &) {}
}

/// Runs on the queue with a live torrent, or not at all.
- (void)with:(NSArray<NSString *> *)identifiers do:(void (^)(Torrent &torrent))work {
    dispatch_async(_queue, ^{
        if (!self->_session) return;
        for (NSString *identifier in identifiers) {
            auto const found = self->_torrents.find(plain(identifier));
            if (found == self->_torrents.end() || !found->second.handle.is_valid()) continue;
            try { work(found->second); } catch (std::exception const &error) { NSLog(@"torrent call failed: %s", error.what()); }
        }
        [self tick];
    });
}

/// Same, for a question about one torrent. `missing` is the answer when it is not there.
- (void)ask:(NSString *)identifier missing:(id)missing completion:(void (^)(id))completion with:(id (^)(Torrent &torrent))work {
    dispatch_async(_queue, ^{
        id answer = missing;
        auto const found = self->_torrents.find(plain(identifier));
        if (self->_session && found != self->_torrents.end() && found->second.handle.is_valid()) {
            try { answer = work(found->second); } catch (std::exception const &error) { NSLog(@"torrent question failed: %s", error.what()); }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(answer); });
    });
}

// MARK: Session

- (void)applySettings:(TBSettings *)settings {
    TBSettings *copy = [settings copy];
    dispatch_async(_queue, ^{ if (self->_session) self->_session->apply_settings(packFrom(copy)); });
}

- (void)setSuspended:(BOOL)suspended {
    dispatch_async(_queue, ^{
        if (!self->_session) return;
        if (suspended) self->_session->pause(); else self->_session->resume();
    });
}

static BOOL parseIPv4(char const *&cursor, char const *end, std::uint32_t &out) {
    out = 0;
    for (int part = 0; part < 4; part++) {
        while (cursor < end && *cursor == ' ') cursor++;
        int value = 0, digits = 0;
        while (cursor < end && *cursor >= '0' && *cursor <= '9' && digits < 4) { value = value * 10 + (*cursor++ - '0'); digits++; }
        if (digits == 0 || value > 255) return NO;
        out = out << 8 | static_cast<std::uint32_t>(value);
        if (part < 3 && (cursor >= end || *cursor++ != '.')) return NO;
    }
    while (cursor < end && *cursor == ' ') cursor++;
    return YES;
}

/// "1.2.3.0 - 1.2.3.255", "1.2.3.0/24" or "1.2.3.4", with anything after it.
static BOOL parseRange(char const *cursor, char const *end, std::uint32_t &first, std::uint32_t &last) {
    if (!parseIPv4(cursor, end, first)) return NO;
    last = first;
    if (cursor < end && *cursor == '/') {
        int const bits = atoi(std::string(cursor + 1, end).c_str());
        if (bits < 1 || bits > 32) return NO;
        last = first | (bits == 32 ? 0 : 0xFFFFFFFFu >> bits);
    } else if (cursor < end && *cursor == '-') {
        return parseIPv4(++cursor, end, last) && last >= first;
    }
    return YES;
}

static char const *lastOf(char const *start, int character, size_t length) {
    for (char const *cursor = start + length; cursor > start;) if (*--cursor == character) return cursor;
    return nullptr;
}

- (void)setBlocklist:(NSData *)list completion:(void (^)(NSInteger))completion {
    dispatch_async(_queue, ^{
        if (!self->_session) return;
        lt::ip_filter filter;
        NSInteger ranges = 0;
        char const *cursor = static_cast<char const *>(list.bytes), *const finish = cursor + list.length;
        while (cursor && cursor < finish) {
            char const *end = static_cast<char const *>(memchr(cursor, '\n', finish - cursor)) ?: finish;
            char const *start = cursor;
            cursor = end + 1;
            if (start == end || *start == '#') continue;
            std::uint32_t first = 0, last = 0;
            // .p2p lines put a name first, which may have anything in it, also a colon. In .dat lines the name comes last.
            if (!parseRange(start, end, first, last)) {
                char const *colon = lastOf(start, ':', end - start);
                if (!colon || !parseRange(colon + 1, end, first, last)) continue;
            }
            filter.add_rule(lt::make_address_v4(first), lt::make_address_v4(last), lt::ip_filter::blocked);
            ranges++;
        }
        self->_session->set_ip_filter(filter);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(ranges); });
    });
}

// MARK: Adding and removing

- (void)register:(lt::torrent_handle const &)handle identifier:(NSString *)identifier draft:(BOOL)draft {
    std::string const key = plain(identifier);
    Torrent torrent;
    torrent.handle = handle;
    torrent.identifier = identifier;
    torrent.isDraft = draft;
    _torrents[key] = std::move(torrent);
    _keys[handle.id()] = key;
    if (!draft) [self save:handle onlyIfModified:NO];
    [self tick];
}

static void apply(NSDictionary<NSNumber *, NSNumber *> *changes, std::vector<lt::download_priority_t> &priorities) {
    [changes enumerateKeysAndObjectsUsingBlock:^(NSNumber *index, NSNumber *priority, BOOL *) {
        auto const place = static_cast<std::size_t>(index.integerValue);
        if (index.integerValue < 0 || place > 5'000'000) return;
        if (priorities.size() <= place) priorities.resize(place + 1, lt::default_priority);
        priorities[place] = lt::download_priority_t(static_cast<std::uint8_t>(priority.integerValue));
    }];
}

- (void)add:(TBSource *)source options:(TBAddOptions *)options completion:(void (^)(NSString *))completion {
    dispatch_async(_queue, ^{
        NSString *problem = nil;
        if (!self->_session) return;
        if (self->_torrents.count(plain(source.identifier))) {
            problem = @"duplicate";
        } else {
            lt::add_torrent_params params = source->_params;
            params.save_path = plain(options.savePath);
            params.flags |= lt::torrent_flags::duplicate_is_error | lt::torrent_flags::update_subscribe;
            if (options.isSequential) params.flags |= lt::torrent_flags::sequential_download;
            if (options.skipsCheck) params.flags |= lt::torrent_flags::seed_mode;
            if (options.isDraft) {
                params.flags |= lt::torrent_flags::default_dont_download;
                params.flags &= ~(lt::torrent_flags::auto_managed | lt::torrent_flags::paused);
            } else if (options.startsPaused) {
                params.flags |= lt::torrent_flags::paused;
                params.flags &= ~lt::torrent_flags::auto_managed;
            }
            apply(options.priorities, params.file_priorities);
            lt::error_code code;
            lt::torrent_handle const handle = self->_session->add_torrent(std::move(params), code);
            if (code) problem = text(code.message()); else [self register:handle identifier:source.identifier draft:options.isDraft];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(problem); });
    });
}

- (void)restore:(NSData *)resumeData identifier:(NSString *)wanted torrentFile:(NSData *)torrentFile paused:(BOOL)paused completion:(void (^)(NSString *, NSString *))completion {
    dispatch_async(_queue, ^{
        if (!self->_session) return;
        NSString *identifier = nil, *problem = nil;
        lt::error_code code;
        lt::add_torrent_params params = lt::read_resume_data(view(resumeData), code);
        if (!code && torrentFile && !params.ti) {
            lt::add_torrent_params file = lt::load_torrent_buffer(view(torrentFile), code, {});
            params.ti = file.ti;
            if (params.trackers.empty()) { params.trackers = file.trackers; params.tracker_tiers = file.tracker_tiers; }
        }
        if (!code) {
            identifier = wanted ?: identifierOf(params.ti ? params.ti->info_hashes() : params.info_hashes);
            if (self->_torrents.count(plain(identifier))) {
                problem = @"duplicate";
            } else {
                params.flags |= lt::torrent_flags::duplicate_is_error | lt::torrent_flags::update_subscribe;
                params.flags &= ~lt::torrent_flags::need_save_resume;
                if (paused) {
                    params.flags |= lt::torrent_flags::paused;
                    params.flags &= ~lt::torrent_flags::auto_managed;
                }
                lt::torrent_handle const handle = self->_session->add_torrent(std::move(params), code);
                if (!code) [self register:handle identifier:identifier draft:NO];
            }
        }
        if (code) problem = text(code.message());
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(identifier, problem); });
    });
}

- (void)confirm:(NSString *)identifier options:(TBAddOptions *)options {
    [self with:@[identifier] do:^(Torrent &torrent) {
        torrent.isDraft = false;
        auto const &handle = torrent.handle;
        std::string const path = plain(options.savePath);
        if (handle.status(lt::torrent_handle::query_save_path).save_path != path) handle.move_storage(path, lt::move_flags_t::reset_save_path);
        handle.unset_flags(lt::torrent_flags::default_dont_download);
        if (auto const info = handle.torrent_file()) {
            std::vector<lt::download_priority_t> priorities(static_cast<std::size_t>(info->layout().num_files()), lt::default_priority);
            apply(options.priorities, priorities);
            handle.prioritize_files(priorities);
        }
        if (options.isSequential) handle.set_flags(lt::torrent_flags::sequential_download);
        if (options.startsPaused) {
            handle.pause();
        } else {
            handle.set_flags(lt::torrent_flags::auto_managed);
            handle.resume();
        }
        [self save:handle onlyIfModified:NO];
    }];
}

- (void)remove:(NSArray<NSString *> *)identifiers deletingFiles:(BOOL)deletingFiles {
    dispatch_async(_queue, ^{
        if (!self->_session) return;
        for (NSString *identifier in identifiers) {
            auto const found = self->_torrents.find(plain(identifier));
            if (found == self->_torrents.end()) continue;
            [self failReaders:found->second];
            auto const handle = found->second.handle;
            bool const draft = found->second.isDraft;
            self->_keys.erase(handle.id());
            self->_torrents.erase(found);
            [self->_changed removeObjectForKey:identifier];
            try {
                self->_session->remove_torrent(handle, deletingFiles || draft ? lt::session_handle::delete_files | lt::session_handle::delete_partfile : lt::session_handle::delete_partfile);
            } catch (std::exception const &) {}
            dispatch_async(dispatch_get_main_queue(), ^{ [self.delegate engineDidRemove:identifier]; });
        }
        [self tick];
    });
}

// MARK: Orders

- (void)pause:(NSArray<NSString *> *)identifiers {
    [self with:identifiers do:^(Torrent &torrent) {
        torrent.handle.unset_flags(lt::torrent_flags::auto_managed);
        torrent.handle.pause(lt::torrent_handle::graceful_pause);
        [self save:torrent.handle onlyIfModified:YES];
    }];
}

- (void)resume:(NSArray<NSString *> *)identifiers ignoringQueue:(BOOL)forced {
    [self with:identifiers do:^(Torrent &torrent) {
        torrent.handle.clear_error();
        if (forced) torrent.handle.unset_flags(lt::torrent_flags::auto_managed); else torrent.handle.set_flags(lt::torrent_flags::auto_managed);
        torrent.handle.resume();
        [self save:torrent.handle onlyIfModified:YES];
    }];
}

- (void)recheck:(NSArray<NSString *> *)identifiers {
    [self with:identifiers do:^(Torrent &torrent) { torrent.handle.clear_error(); torrent.handle.force_recheck(); }];
}

- (void)reannounce:(NSArray<NSString *> *)identifiers {
    [self with:identifiers do:^(Torrent &torrent) {
        torrent.handle.force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval);
        torrent.handle.force_dht_announce();
    }];
}

- (void)moveInQueue:(NSArray<NSString *> *)identifiers to:(TBQueueMove)place {
    BOOL const reversed = place == TBQueueMoveTop || place == TBQueueMoveDown;
    [self with:reversed ? identifiers.reverseObjectEnumerator.allObjects : identifiers do:^(Torrent &torrent) {
        switch (place) {
            case TBQueueMoveTop: torrent.handle.queue_position_top(); break;
            case TBQueueMoveUp: torrent.handle.queue_position_up(); break;
            case TBQueueMoveDown: torrent.handle.queue_position_down(); break;
            case TBQueueMoveBottom: torrent.handle.queue_position_bottom(); break;
        }
    }];
}

- (void)setSequential:(BOOL)sequential identifiers:(NSArray<NSString *> *)identifiers {
    [self with:identifiers do:^(Torrent &torrent) {
        if (sequential) torrent.handle.set_flags(lt::torrent_flags::sequential_download); else torrent.handle.unset_flags(lt::torrent_flags::sequential_download);
    }];
}

- (void)setSuperSeeding:(BOOL)superSeeding identifiers:(NSArray<NSString *> *)identifiers {
    [self with:identifiers do:^(Torrent &torrent) {
        if (superSeeding) torrent.handle.set_flags(lt::torrent_flags::super_seeding); else torrent.handle.unset_flags(lt::torrent_flags::super_seeding);
    }];
}

- (void)setDownloadLimit:(NSInteger)download uploadLimit:(NSInteger)upload identifiers:(NSArray<NSString *> *)identifiers {
    [self with:identifiers do:^(Torrent &torrent) {
        torrent.handle.set_download_limit(download > 0 ? static_cast<int>(download) : -1);
        torrent.handle.set_upload_limit(upload > 0 ? static_cast<int>(upload) : -1);
        [self save:torrent.handle onlyIfModified:YES];
    }];
}

- (void)move:(NSString *)identifier to:(NSString *)path {
    [self with:@[identifier] do:^(Torrent &torrent) { torrent.handle.move_storage(plain(path), lt::move_flags_t::dont_replace); }];
}

- (void)setPriorities:(NSDictionary<NSNumber *, NSNumber *> *)changes identifier:(NSString *)identifier {
    [self with:@[identifier] do:^(Torrent &torrent) {
        auto priorities = torrent.handle.get_file_priorities();
        std::size_t const count = priorities.size();
        apply(changes, priorities);
        priorities.resize(count, lt::default_priority);
        torrent.handle.prioritize_files(priorities);
        [self save:torrent.handle onlyIfModified:NO];
    }];
}

- (void)renameFile:(NSInteger)index to:(NSString *)path identifier:(NSString *)identifier {
    std::string const name = plain(path);
    if (name.empty() || name.front() == '/' || containsParentFolder(name)) return;
    [self with:@[identifier] do:^(Torrent &torrent) { torrent.handle.rename_file(lt::file_index_t(static_cast<int>(index)), name); }];
}

- (void)setTrackers:(NSArray<NSArray<NSString *> *> *)tiers identifier:(NSString *)identifier {
    [self with:@[identifier] do:^(Torrent &torrent) {
        std::vector<lt::announce_entry> entries;
        std::uint8_t tier = 0;
        for (NSArray<NSString *> *urls in tiers) {
            for (NSString *url in urls) {
                lt::announce_entry entry(plain(url));
                entry.tier = tier;
                entries.push_back(std::move(entry));
            }
            if (tier < 255) tier++;
        }
        torrent.handle.replace_trackers(entries);
        torrent.handle.force_reannounce();
        [self save:torrent.handle onlyIfModified:NO];
    }];
}

- (void)addTrackers:(NSArray<NSString *> *)urls identifier:(NSString *)identifier {
    [self with:@[identifier] do:^(Torrent &torrent) {
        std::uint8_t tier = 0;
        for (auto const &entry : torrent.handle.trackers()) tier = std::max(tier, static_cast<std::uint8_t>(std::min(entry.tier + 1, 255)));
        for (NSString *url in urls) {
            lt::announce_entry entry(plain(url));
            entry.tier = tier;
            torrent.handle.add_tracker(entry);
        }
        [self save:torrent.handle onlyIfModified:NO];
    }];
}

- (void)connect:(NSString *)identifier toHost:(NSString *)host port:(NSInteger)port {
    [self with:@[identifier] do:^(Torrent &torrent) {
        lt::error_code code;
        auto const address = lt::make_address(plain(host), code);
        if (!code) torrent.handle.connect_peer(lt::tcp::endpoint(address, static_cast<std::uint16_t>(port)));
    }];
}

// MARK: Questions

- (void)files:(NSString *)identifier completion:(void (^)(NSArray<TBFile *> *))completion {
    [self ask:identifier missing:@[] completion:completion with:^id(Torrent &torrent) {
        auto const info = torrent.handle.torrent_file();
        if (!info) return @[];
        return filesOf(info->layout(), torrent.handle.get_renamed_files(), torrent.handle.file_progress(), torrent.handle.get_file_priorities());
    }];
}

- (void)peers:(NSString *)identifier completion:(void (^)(NSArray<TBPeer *> *))completion {
    [self ask:identifier missing:@[] completion:completion with:^id(Torrent &torrent) {
        std::vector<lt::peer_info> peers;
        torrent.handle.get_peer_info(peers);
        NSMutableArray *list = [NSMutableArray arrayWithCapacity:peers.size()];
        for (auto const &peer : peers) {
            if (peer.flags & (lt::peer_info::connecting | lt::peer_info::handshake | lt::peer_info::i2p_socket)) continue;
            [list addObject:[[TBPeer alloc] initWithPeer:peer]];
        }
        return list;
    }];
}

- (void)trackers:(NSString *)identifier completion:(void (^)(NSArray<TBTracker *> *))completion {
    [self ask:identifier missing:@[] completion:completion with:^id(Torrent &torrent) {
        NSMutableArray *list = [NSMutableArray array];
        for (auto const &entry : torrent.handle.trackers()) [list addObject:[[TBTracker alloc] initWithEntry:entry]];
        return list;
    }];
}

- (void)pieces:(NSString *)identifier completion:(void (^)(NSData *))completion {
    [self ask:identifier missing:[NSData data] completion:completion with:^id(Torrent &torrent) {
        auto const info = torrent.handle.torrent_file();
        if (!info) return [NSData data];
        auto const status = torrent.handle.status(lt::torrent_handle::query_pieces);
        NSMutableData *data = [NSMutableData dataWithLength:static_cast<NSUInteger>(info->num_pieces())];
        auto *out = static_cast<std::uint8_t *>(data.mutableBytes);
        auto const priorities = torrent.handle.get_piece_priorities();
        for (int piece = 0; piece < info->num_pieces(); piece++) {
            bool const have = status.is_seeding || (piece < status.pieces.size() && status.pieces[lt::piece_index_t(piece)]);
            bool const wanted = std::size_t(piece) >= priorities.size() || priorities[std::size_t(piece)] != lt::dont_download;
            out[piece] = have ? 3 : wanted ? 0 : 1;
        }
        for (auto const &partial : torrent.handle.get_download_queue()) {
            int const piece = static_cast<int>(partial.piece_index);
            if (piece >= 0 && piece < info->num_pieces() && out[piece] != 3) out[piece] = 2;
        }
        return data;
    }];
}

- (void)magnet:(NSString *)identifier completion:(void (^)(NSString *))completion {
    [self ask:identifier missing:@"" completion:completion with:^id(Torrent &torrent) { return text(lt::make_magnet_uri(torrent.handle.get_resume_data())); }];
}

- (void)torrentFile:(NSString *)identifier completion:(void (^)(NSData *))completion {
    [self ask:identifier missing:nil completion:completion with:^id(Torrent &torrent) {
        auto const params = torrent.handle.get_resume_data(lt::torrent_handle::save_info_dict);
        return params.ti ? bytes(lt::write_torrent_file_buf(params, lt::write_flags::allow_missing_piece_layer)) : nil;
    }];
}

// MARK: Reading while it downloads

- (void)failReaders:(Torrent &)torrent {
    for (auto &[piece, readers] : torrent.readers) for (auto &reader : readers) reader.completion(nil);
    torrent.readers.clear();
}

- (void)read:(NSString *)identifier file:(NSInteger)index offset:(int64_t)offset length:(NSInteger)length completion:(void (^)(NSData *))completion {
    void (^answer)(NSData *) = ^(NSData *data) { dispatch_async(dispatch_get_main_queue(), ^{ completion(data); }); };
    dispatch_async(_queue, ^{
        auto const found = self->_torrents.find(plain(identifier));
        if (!self->_session || found == self->_torrents.end() || !found->second.handle.is_valid()) return answer(nil);
        auto &torrent = found->second;
        auto const info = torrent.handle.torrent_file();
        lt::file_index_t const file(static_cast<int>(index));
        if (!info || index < 0 || index >= info->layout().num_files() || offset < 0 || length <= 0 || offset >= info->layout().file_size(file)) return answer(nil);
        lt::peer_request const place = info->layout().map_file(file, offset, 0);
        int64_t const available = MIN(int64_t(length), info->layout().file_size(file) - offset);
        int const count = static_cast<int>(MIN(available, int64_t(info->piece_size(place.piece) - place.start)));
        int const piece = static_cast<int>(place.piece);
        torrent.readers[piece].push_back({place.start, count, answer});
        // The piece now, and the ones that follow soon after.
        torrent.handle.set_piece_deadline(place.piece, 0, lt::torrent_handle::alert_when_available);
        int const ahead = MAX(4, 24 * 1024 * 1024 / MAX(info->piece_length(), 1));
        int const last = static_cast<int>(info->layout().map_file(file, info->layout().file_size(file) - 1, 0).piece);
        for (int next = piece + 1; next <= MIN(piece + ahead, last); next++) {
            if (!torrent.handle.have_piece(lt::piece_index_t(next)) && !torrent.readers.count(next)) torrent.handle.set_piece_deadline(lt::piece_index_t(next), (next - piece) * 400);
        }
    });
}

- (void)prepareStreaming:(NSString *)identifier file:(NSInteger)index {
    [self with:@[identifier] do:^(Torrent &torrent) {
        auto const info = torrent.handle.torrent_file();
        lt::file_index_t const file(static_cast<int>(index));
        if (!info || index < 0 || index >= info->layout().num_files() || info->layout().file_size(file) == 0) return;
        if (torrent.handle.file_priority(file) == lt::dont_download) torrent.handle.file_priority(file, lt::default_priority);
        torrent.handle.set_flags(lt::torrent_flags::sequential_download);
        int const first = static_cast<int>(info->layout().map_file(file, 0, 0).piece);
        int const last = static_cast<int>(info->layout().map_file(file, info->layout().file_size(file) - 1, 0).piece);
        int const edge = MAX(1, 4 * 1024 * 1024 / MAX(info->piece_length(), 1));
        for (int step = 0; step < edge; step++) {
            if (first + step <= last) torrent.handle.set_piece_deadline(lt::piece_index_t(first + step), 200 * (step + 1));
            if (last - step >= first) torrent.handle.set_piece_deadline(lt::piece_index_t(last - step), 300 * (step + 1));
        }
    }];
}

- (void)gotPiece:(lt::read_piece_alert const *)alert {
    auto const key = _keys.find(alert->handle.id());
    if (key == _keys.end()) return;
    auto &waiting = _torrents[key->second].readers;
    auto const found = waiting.find(static_cast<int>(alert->piece));
    if (found == waiting.end()) return;
    auto const readers = std::move(found->second);
    waiting.erase(found);
    for (auto const &reader : readers) {
        BOOL const fits = !alert->error && alert->buffer && reader.start + reader.length <= alert->size;
        reader.completion(fits ? [NSData dataWithBytes:alert->buffer.get() + reader.start length:static_cast<NSUInteger>(reader.length)] : nil);
    }
}

// MARK: News

- (void)readAlerts {
    if (!_session) return;
    std::vector<lt::alert *> alerts;
    _session->pop_alerts(&alerts);
    for (lt::alert *alert : alerts) {
        if (auto const *updates = lt::alert_cast<lt::state_update_alert>(alert)) {
            for (auto const &status : updates->status) {
                auto const key = _keys.find(status.handle.id());
                if (key == _keys.end()) continue;
                NSString *identifier = _torrents[key->second].identifier;
                _changed[identifier] = [[TBStatus alloc] initWithStatus:status identifier:identifier];
            }
        } else if (auto const *stats = lt::alert_cast<lt::session_stats_alert>(alert)) {
            [self publish:stats];
        } else if (auto const *saved = lt::alert_cast<lt::save_resume_data_alert>(alert)) {
            NSString *identifier = [self identifierFor:saved->handle];
            if (identifier) {
                NSData *data = bytes(lt::write_resume_data_buf(saved->params));
                [self tell:^(id<TBEngineDelegate> delegate) { [delegate engineDidSave:data identifier:identifier]; }];
            }
            [self saveEnded];
        } else if (lt::alert_cast<lt::save_resume_data_failed_alert>(alert)) {
            [self saveEnded];
        } else if (auto const *piece = lt::alert_cast<lt::read_piece_alert>(alert)) {
            [self gotPiece:piece];
        } else if (auto const *finished = lt::alert_cast<lt::torrent_finished_alert>(alert)) {
            NSString *identifier = [self identifierFor:finished->handle];
            if (!identifier || _torrents[plain(identifier)].isDraft) continue;
            // It also comes when a torrent that was already complete starts: only what was downloaded now is news.
            BOOL const isNews = finished->handle.status({}).total_payload_download > 0;
            [self save:finished->handle onlyIfModified:NO];
            if (isNews) [self tell:^(id<TBEngineDelegate> delegate) { [delegate engineDidFinish:identifier]; }];
        } else if (auto const *metadata = lt::alert_cast<lt::metadata_received_alert>(alert)) {
            NSString *identifier = [self identifierFor:metadata->handle];
            if (!identifier) continue;
            if (!_torrents[plain(identifier)].isDraft) [self save:metadata->handle onlyIfModified:NO];
            [self tell:^(id<TBEngineDelegate> delegate) { [delegate engineDidReceiveMetadata:identifier]; }];
            [self tick];
        } else if (auto const *moved = lt::alert_cast<lt::storage_moved_alert>(alert)) {
            [self moved:moved->handle error:nil];
        } else if (auto const *unmoved = lt::alert_cast<lt::storage_moved_failed_alert>(alert)) {
            [self moved:unmoved->handle error:text(unmoved->error.message())];
        } else if (auto const *renamed = lt::alert_cast<lt::file_renamed_alert>(alert)) {
            [self save:renamed->handle onlyIfModified:NO];
        } else if (auto const *deaf = lt::alert_cast<lt::listen_failed_alert>(alert)) {
            NSString *message = text(deaf->error.message());
            [self tell:^(id<TBEngineDelegate> delegate) { [delegate engineDidFailListening:message]; }];
        }
    }
}

- (NSString *)identifierFor:(lt::torrent_handle const &)handle {
    auto const key = _keys.find(handle.id());
    return key == _keys.end() ? nil : _torrents[key->second].identifier;
}

- (void)tell:(void (^)(id<TBEngineDelegate>))news {
    dispatch_async(dispatch_get_main_queue(), ^{ if (self.delegate) news(self.delegate); });
}

- (void)moved:(lt::torrent_handle const &)handle error:(NSString *)error {
    NSString *identifier = [self identifierFor:handle];
    if (!identifier) return;
    [self save:handle onlyIfModified:NO];
    [self tell:^(id<TBEngineDelegate> delegate) { [delegate engineDidMove:identifier error:error]; }];
}

- (void)publish:(lt::session_stats_alert const *)alert {
    auto const counters = alert->counters();
    int64_t const received = counters[_receivedMetric], sent = counters[_sentMetric];
    CFAbsoluteTime const now = CFAbsoluteTimeGetCurrent(), elapsed = now - _lastStats;
    // Orders ask for news right away; two of them in a row would give a meaningless speed.
    static NSInteger const none = -1;
    NSInteger down = none, up = none;
    if (elapsed > 0.45) {
        down = _lastStats > 0 ? static_cast<NSInteger>((received - _lastReceived) / elapsed) : 0;
        up = _lastStats > 0 ? static_cast<NSInteger>((sent - _lastSent) / elapsed) : 0;
        _lastReceived = received;
        _lastSent = sent;
        _lastStats = now;
    }
    TBStats *stats = [[TBStats alloc] initWithDown:down up:up nodes:counters[_nodesMetric] peers:counters[_peersMetric] downloaded:received uploaded:sent
                                         listening:_session->is_listening() reachable:counters[_incomingMetric] != 0 port:_session->listen_port()];
    NSArray *changed = _changed.allValues;
    [_changed removeAllObjects];
    [self tell:^(id<TBEngineDelegate> delegate) { [delegate engineDidUpdate:changed stats:stats]; }];
}

// MARK: Saving and leaving

- (void)saveEnded {
    if (_pendingSaves > 0) _pendingSaves--;
    if (_pendingSaves == 0 && _onSaved) {
        void (^done)(void) = _onSaved;
        _onSaved = nil;
        done();
    }
}

- (void)saveChanged { dispatch_async(_queue, ^{ if (self->_session) [self saveModified]; }); }

- (void)shutdown:(void (^)(NSData *))completion {
    dispatch_async(_queue, ^{
        if (!self->_session) return dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        dispatch_source_cancel(self->_timer);
        self->_session->pause();
        for (auto &[key, torrent] : self->_torrents) [self failReaders:torrent];
        [self saveModified];
        __block BOOL isDone = NO;
        void (^finish)(void) = ^{
            if (isDone) return;
            isDone = YES;
            NSData *state = nil;
            try { state = bytes(lt::write_session_params_buf(self->_session->session_state(lt::session_handle::save_dht_state), lt::session_handle::save_dht_state)); } catch (std::exception const &) {}
            self->_session->set_alert_notify([] {});
            self->_torrents.clear();
            self->_keys.clear();
            // The proxy waits for the goodbyes to the trackers; that must not hold anybody.
            auto proxy = std::make_shared<lt::session_proxy>(self->_session->abort());
            self->_session.reset();
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ (void)proxy; });
            dispatch_async(dispatch_get_main_queue(), ^{ completion(state); });
        };
        if (self->_pendingSaves == 0) return finish();
        self->_onSaved = finish;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), self->_queue, finish);
    });
}
@end

// MARK: - Making torrents

@implementation TBMaker
+ (void)makeFrom:(NSString *)path pieceSize:(NSInteger)pieceSize trackers:(NSArray<NSString *> *)trackers webSeeds:(NSArray<NSString *> *)webSeeds comment:(NSString *)comment
       isPrivate:(BOOL)isPrivate progress:(void (^)(double))progress completion:(void (^)(NSData *, NSString *))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSData *data = nil;
        NSString *problem = nil;
        try {
            auto files = lt::list_files(plain(path), [](std::string const &file) {
                auto const slash = file.find_last_of('/');
                return file.compare(slash == std::string::npos ? 0 : slash + 1, std::string::npos, ".DS_Store") != 0;
            });
            if (files.empty()) {
                problem = @"empty";
            } else {
                lt::create_torrent torrent(std::move(files), static_cast<int>(pieceSize), lt::create_torrent::v1_only);
                int tier = 0;
                for (NSString *tracker in trackers) torrent.add_tracker(plain(tracker), tier++);
                for (NSString *seed in webSeeds) torrent.add_url_seed(plain(seed));
                if (comment.length) torrent.set_comment(comment.UTF8String);
                torrent.set_creator("Magnetar");
                torrent.set_creation_date(std::time(nullptr));
                torrent.set_priv(isPrivate);
                lt::error_code code;
                int const total = torrent.num_pieces();
                int shown = -1;
                lt::set_piece_hashes(torrent, plain(path.stringByDeletingLastPathComponent), [&](lt::piece_index_t piece) {
                    int const percent = total > 0 ? (static_cast<int>(piece) + 1) * 100 / total : 100;
                    if (percent == shown) return;
                    shown = percent;
                    dispatch_async(dispatch_get_main_queue(), ^{ progress(percent / 100.0); });
                }, code);
                if (code) problem = text(code.message()); else data = bytes(torrent.generate_buf());
            }
        } catch (std::exception const &error) {
            problem = text(std::string(error.what()));
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(data, problem); });
    });
}
@end

NSString *TBBencodedString(NSData *data, NSString *key) {
    lt::error_code code;
    lt::bdecode_node const node = lt::bdecode(view(data), code);
    if (code || node.type() != lt::bdecode_node::dict_t) return nil;
    auto const found = node.dict_find_string(plain(key));
    return found ? text(found.string_value().data(), found.string_value().size()) : nil;
}
