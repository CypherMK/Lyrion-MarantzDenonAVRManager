use strict;
use warnings;
use Cwd qw(abs_path);

my $test_num = 0;
my $failures = 0;

sub is {
    my ($got, $expected, $desc) = @_;
    $test_num++;
    my $equal = (!defined($got) && !defined($expected))
             || (defined($got) && defined($expected) && "$got" eq "$expected");
    if ($equal) {
        print "ok $test_num - $desc\n";
        return 1;
    } else {
        $failures++;
        my $g = defined($got) ? "'$got'" : 'undef';
        my $e = defined($expected) ? "'$expected'" : 'undef';
        print "not ok $test_num - $desc\n#   got: $g\n#   expected: $e\n";
        return 0;
    }
}

sub ok {
    my ($cond, $desc) = @_;
    return is($cond ? 1 : 0, 1, $desc);
}

my $script_dir  = abs_path($0);
$script_dir     =~ s{/[^/]+$}{};
my $plugin_root = abs_path("$script_dir/..");
unshift @INC, $plugin_root;

my $CURRENT_CSRF_TOKEN = 'valid-token-xyz-123';
my $LAST_HTTP_CODE = 200;

BEGIN {
    $INC{'Slim/Plugin/Base.pm'} = __FILE__;
    package Slim::Plugin::Base;
    sub new { bless {}, shift }

    $INC{'Slim/Web/Settings.pm'} = __FILE__;
    package Slim::Web::Settings;
    sub new { bless {}, shift }
    sub name {}

    $INC{'Slim/Web/Pages.pm'} = __FILE__;
    package Slim::Web::Pages;
    sub addPageFunction {}
    sub addPageLinks {}

    $INC{'Slim/Web/HTTP/CSRF.pm'} = __FILE__;
    package Slim::Web::HTTP::CSRF;
    sub token { return $CURRENT_CSRF_TOKEN; }
    sub protectName { return $_[1]; }
    sub protectURI { return $_[1]; }

    $INC{'Slim/Control/Request.pm'} = __FILE__;
    package Slim::Control::Request;
    sub addDispatch {}

    $INC{'Slim/Utils/Prefs.pm'} = __FILE__;
    package Slim::Utils::Prefs;
    use Exporter 'import';
    our @EXPORT = qw(preferences);
    sub preferences { return bless {}, 'Mock::SecPrefs'; }

    package Mock::SecPrefs;
    our %STORE = (
        ip           => '192.168.1.50',
        port         => '8080',
        r2_ip        => '203.0.113.20',
        r2_port      => '8080',
        sync_volume  => 1,
    );
    sub get { my ($s, $k) = @_; return exists $STORE{$k} ? $STORE{$k} : ''; }
    sub set { my ($s, $k, $v) = @_; $STORE{$k} = $v; }
    sub init {
        my ($s, $hash) = @_;
        for my $k (keys %$hash) {
            $STORE{$k} = $hash->{$k} unless exists $STORE{$k};
        }
    }
    sub setChange {}

    $INC{'Slim/Utils/Log.pm'} = __FILE__;
    package Slim::Utils::Log;
    use Exporter 'import';
    our @EXPORT = qw(logger);
    sub logger { return bless {}, 'Mock::SecLog'; }
    sub addLogCategory { return bless {}, 'Mock::SecLog'; }

    package Mock::SecLog;
    sub is_debug { 0 }
    sub is_info  { 0 }
    sub debug {}
    sub info  {}
    sub warn  {}
    sub error {}

    $INC{'Slim/Utils/Timers.pm'} = __FILE__;
    package Slim::Utils::Timers;
    sub setTimer {}
    sub killTimers {}

    $INC{'Slim/Utils/Strings.pm'} = __FILE__;
    package Slim::Utils::Strings;
    use Exporter 'import';
    our @EXPORT = qw(string);
    sub string { return $_[0]; }

    $INC{'Slim/Networking/SimpleAsyncHTTP.pm'} = __FILE__;
    package Slim::Networking::SimpleAsyncHTTP;
    sub new { bless {}, shift }
    sub get { die "Should never make outbound HTTP request for blocked target"; }
    sub post { die "Should never make outbound HTTP request for blocked target"; }

    package Mock::HttpClient;
    sub new {
        my ($cls, %args) = @_;
        return bless \%args, $cls;
    }
    sub method { return $_[0]->{method} || 'GET'; }
    sub header {
        my ($self, $name) = @_;
        return '' unless $self->{headers} && ref($self->{headers}) eq 'HASH';
        for my $k (keys %{$self->{headers}}) {
            return $self->{headers}{$k} if lc($k) eq lc($name);
        }
        return '';
    }
    sub peerhost { return $_[0]->{peerhost} || '192.168.1.10'; }

    package Mock::Response;
    sub new { bless {}, shift }
    sub code {
        my ($self, $c) = @_;
        $LAST_HTTP_CODE = $c if defined $c;
        return $LAST_HTTP_CODE;
    }
    sub content_type {}
    sub header {}
}

BEGIN {
    unless (eval { require JSON::XS; 1 } || eval { require JSON; 1 } || eval { require JSON::PP; 1 }) {
        $INC{'JSON/PP.pm'} = __FILE__;
        package JSON::PP;
        sub new { bless {}, shift }
        sub utf8 { $_[0] }
        sub _esc {
            my $s = shift;
            $s =~ s/\\/\\\\/g;
            $s =~ s/"/\\"/g;
            $s =~ s/\r/\\r/g;
            $s =~ s/\n/\\n/g;
            return '"' . $s . '"';
        }
        sub _enc {
            my $v = shift;
            return 'null' unless defined $v;
            return '[' . join(',', map { _enc($_) } @$v) . ']' if ref($v) eq 'ARRAY';
            if (ref($v) eq 'HASH') {
                return '{' . join(',', map { _esc($_) . ':' . _enc($v->{$_}) } sort keys %$v) . '}';
            }
            return "$v" if $v =~ /^-?(?:0|[1-9]\d*)(?:\.\d+)?$/ && !($v =~ /^0\d/);
            return _esc("$v");
        }
        sub encode_json ($) { return _enc($_[0]); }
        sub encode { return _enc($_[1]); }
        sub _parse_val;
        sub decode_json ($) {
            my $s = shift;
            $s =~ s/^\s+|\s+$//g;
            my $pos = 0;
            my $len = length($s);
            my $ws = sub { $pos++ while $pos < $len && substr($s, $pos, 1) =~ /\s/; };
            my $parse_str = sub {
                $pos++; # opening quote
                my $out = '';
                while ($pos < $len) {
                    my $c = substr($s, $pos++, 1);
                    last if $c eq '"';
                    if ($c eq '\\') {
                        my $n = substr($s, $pos++, 1);
                        $out .= $n eq 'n' ? "\n" : $n eq 'r' ? "\r" : $n eq 't' ? "\t" : $n;
                    } else { $out .= $c; }
                }
                return $out;
            };
            my $pv;
            $pv = sub {
                $ws->();
                return undef if $pos >= $len;
                my $c = substr($s, $pos, 1);
                return $parse_str->() if $c eq '"';
                if ($c eq '{') {
                    $pos++; my %h;
                    $ws->();
                    if ($pos < $len && substr($s, $pos, 1) eq '}') { $pos++; return \%h; }
                    while ($pos < $len) {
                        $ws->(); my $k = $parse_str->();
                        $ws->(); $pos++ if substr($s, $pos, 1) eq ':';
                        $h{$k} = $pv->();
                        $ws->();
                        my $sep = substr($s, $pos++, 1);
                        last if $sep eq '}';
                    }
                    return \%h;
                }
                if ($c eq '[') {
                    $pos++; my @a;
                    $ws->();
                    if ($pos < $len && substr($s, $pos, 1) eq ']') { $pos++; return \@a; }
                    while ($pos < $len) {
                        push @a, $pv->();
                        $ws->();
                        my $sep = substr($s, $pos++, 1);
                        last if $sep eq ']';
                    }
                    return \@a;
                }
                if (substr($s, $pos) =~ /^(-?\d+(?:\.\d+)?)/) { $pos += length($1); return 0 + $1; }
                if (substr($s, $pos) =~ /^(true|false|null)/) { $pos += length($1); return $1 eq 'true' ? 1 : $1 eq 'false' ? 0 : undef; }
                return undef;
            };
            return $pv->();
        }
        sub decode { return decode_json($_[1]); }
    }
}
require JSON::PP;
require MarantzDenonAVRManager::Plugin;
require MarantzDenonAVRManager::Settings;
require MarantzDenonAVRManager::Control;

sub call_ajax {
    my ($fn, $params, $client) = @_;
    $LAST_HTTP_CODE = 200;
    my $resp = Mock::Response->new();
    my $out = '';
    $fn->(undef, $params, sub { $out = ${ $_[2] }; }, $client, $resp);
    my $decoded = eval { JSON::PP::decode_json($out) } || {};
    return ($LAST_HTTP_CODE, $decoded);
}

# 1. SSRF guard (_isPrivateOrSavedTarget)
ok(Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('192.168.1.100', 1), 'Allows RFC1918 192.168.x.x');
ok(Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('10.0.0.42', 1), 'Allows RFC1918 10.x.x.x');
ok(Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('172.16.5.9', 1), 'Allows RFC1918 172.16.x.x');
ok(Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('172.31.255.1', 1), 'Allows RFC1918 172.31.x.x');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('172.32.0.1', 1), 'Blocks 172.32.0.1 (public)');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('127.0.0.1', 1), 'Blocks loopback 127.0.0.1');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('169.254.169.254', 1), 'Blocks cloud metadata 169.254.169.254');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('0.0.0.0', 1), 'Blocks unspecified 0.0.0.0');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('224.0.0.1', 1), 'Blocks multicast 224.0.0.1');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('240.0.0.1', 1), 'Blocks reserved 240.0.0.1');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('8.8.8.8', 1), 'Blocks unsaved public IP 8.8.8.8');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('999.1.1.1', 1), 'Blocks invalid octet 999.1.1.1');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('192.168.1.1@evil.com', 1), 'Blocks userinfo/host trick');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget("192.168.1.1\r\nHost: evil", 1), 'Blocks CRLF in IP');
ok(Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('203.0.113.20', 2), 'Allows exact saved IP for receiver 2');
ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('203.0.113.20', 1), 'Does not allow receiver 2 saved IP on receiver 1');

# 2. Even if loopback/metadata is somehow saved in prefs, still block it
{
    local $Mock::SecPrefs::STORE{ip} = '169.254.169.254';
    ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('169.254.169.254', 1), 'Blocks 169.254.169.254 even if saved');
    local $Mock::SecPrefs::STORE{ip} = '127.0.0.1';
    ok(!Plugins::MarantzDenonAVRManager::Plugin::_isPrivateOrSavedTarget('127.0.0.1', 1), 'Blocks 127.0.0.1 even if saved');
}

# 3. AJAX endpoints block SSRF targets even with valid CSRF token
my $valid_post = Mock::HttpClient->new(method => 'POST', headers => { 'X-CSRF-Token' => $CURRENT_CSRF_TOKEN });
my $valid_get  = Mock::HttpClient->new(method => 'GET',  headers => { 'X-CSRF-Token' => $CURRENT_CSRF_TOKEN });

for my $bad_ip ('169.254.169.254', '127.0.0.1', '8.8.8.8', 'evil.example.com') {
    my ($c1, $d1) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::detectReceiverAjax, { rec => 1, ip => $bad_ip }, $valid_get);
    is($d1->{success}, 0, "detectReceiverAjax blocks $bad_ip");

    my ($c2, $d2) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::fetchCustomNamesAjax, { rec => 1, ip => $bad_ip }, $valid_get);
    is($d2->{success}, 0, "fetchCustomNamesAjax blocks $bad_ip");

    my ($c3, $d3) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::discoverReceiversAjax, { rec => 1, ip => $bad_ip }, $valid_get);
    is($d3->{success}, 0, "discoverReceiversAjax blocks ip hint $bad_ip");
}

# 4. CSRF, same-origin, and POST method enforcement across all sensitive AJAX endpoints
my $no_token_post = Mock::HttpClient->new(method => 'POST', headers => {});
my $bad_token_get = Mock::HttpClient->new(method => 'GET',  headers => { 'X-CSRF-Token' => 'wrong-token' });
my $cross_origin  = Mock::HttpClient->new(method => 'POST', headers => {
    'X-CSRF-Token' => $CURRENT_CSRF_TOKEN,
    'Host'         => 'lms.local:9000',
    'Origin'       => 'https://evil.example',
});
my $same_origin   = Mock::HttpClient->new(method => 'POST', headers => {
    'X-CSRF-Token' => $CURRENT_CSRF_TOKEN,
    'Host'         => 'lms.local:9000',
    'Origin'       => 'http://lms.local:9000',
});

my ($code_b1, $b1) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::exportBackupAjax, {}, undef);
is($code_b1, 403, 'exportBackupAjax returns 403 without CSRF token');
is($b1->{success}, 0, 'exportBackupAjax denies request without CSRF token');

my ($code_b2, $b2) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::exportBackupAjax, { csrfToken => $CURRENT_CSRF_TOKEN }, $same_origin);
is($code_b2, 200, 'exportBackupAjax returns 200 with valid CSRF token');
is($b2->{success}, 1, 'exportBackupAjax succeeds with valid CSRF token');

my ($code_r1, $r1) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::restoreBackupAjax, {
    backup_json => '{"plugin":"MarantzDenonAVRManager","prefs":{"port":"8080"}}',
}, $no_token_post);
is($code_r1, 403, 'restoreBackupAjax returns 403 without CSRF token');

my ($code_r2, $r2) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::restoreBackupAjax, {
    backup_json => '{"plugin":"MarantzDenonAVRManager","prefs":{"port":"8080"}}',
    csrfToken   => $CURRENT_CSRF_TOKEN,
}, $valid_get);
is($code_r2, 403, 'restoreBackupAjax returns 403 on GET request');

my ($code_r3, $r3) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::restoreBackupAjax, {
    backup_json => '{"plugin":"MarantzDenonAVRManager","prefs":{"port":"8080"}}',
    csrfToken   => $CURRENT_CSRF_TOKEN,
}, $cross_origin);
is($code_r3, 403, 'restoreBackupAjax returns 403 on cross-origin request');

my ($code_d1, $d1_csrf) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::detectReceiverAjax, { rec => 1, ip => '192.168.1.50' }, $bad_token_get);
is($code_d1, 403, 'detectReceiverAjax returns 403 with invalid CSRF token');

my ($code_c1, $c1_csrf) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::fetchCustomNamesAjax, { rec => 1, ip => '192.168.1.50' }, $bad_token_get);
is($code_c1, 403, 'fetchCustomNamesAjax returns 403 with invalid CSRF token');

my ($code_s1, $s1_csrf) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::discoverReceiversAjax, { rec => 1 }, $bad_token_get);
is($code_s1, 403, 'discoverReceiversAjax returns 403 with invalid CSRF token');

my ($code_ctrl1, $ctrl1) = call_ajax(\&Plugins::MarantzDenonAVRManager::Control::controlAjax, { rec => 1, zone => 'MV', action => 'power', value => 'on' }, $bad_token_get);
is($code_ctrl1, 403, 'controlAjax action returns 403 with invalid CSRF token');
is($ctrl1->{ok}, 0, 'controlAjax denies mutating action without valid CSRF token');

# 5. restoreBackupAjax rejects non-private IP targets
my ($code_r4, $r4) = call_ajax(\&Plugins::MarantzDenonAVRManager::Settings::restoreBackupAjax, {
    backup_json => '{"plugin":"MarantzDenonAVRManager","prefs":{"ip":"169.254.169.254","r2_ip":"127.0.0.1","port":"8080"}}',
    csrfToken   => $CURRENT_CSRF_TOKEN,
}, $same_origin);
is($code_r4, 200, 'restoreBackupAjax processes payload with unsafe IPs skipped');
is($r4->{success}, 1, 'restoreBackupAjax restores safe port while skipping unsafe IPs');
is($Mock::SecPrefs::STORE{ip}, '192.168.1.50', 'restoreBackupAjax does not overwrite ip with 169.254.169.254');
is($Mock::SecPrefs::STORE{r2_ip}, '203.0.113.20', 'restoreBackupAjax does not overwrite r2_ip with 127.0.0.1');

# 6. CRLF / control character rejection & command whitelisting
is(Plugins::MarantzDenonAVRManager::Plugin::_cleanCmdParam("SICBL/SAT\r\nPWSTANDBY"), '', '_cleanCmdParam rejects CRLF injection');
is(Plugins::MarantzDenonAVRManager::Plugin::_cleanCmdParam("PSDIRAC 1\nPWSTANDBY"), '', '_cleanCmdParam rejects LF injection');
is(Plugins::MarantzDenonAVRManager::Plugin::_cleanCmdParam("MSSTEREO\x00"), '', '_cleanCmdParam rejects NUL byte');
is(Plugins::MarantzDenonAVRManager::Plugin::_cleanCmdParam('  ?SICBL/SAT  '), 'SICBL/SAT', '_cleanCmdParam still trims whitespace and leading ?');

is(Plugins::MarantzDenonAVRManager::Plugin::_formatRoomPresetCmd('SPPR 2'), 'SPPR 2', '_formatRoomPresetCmd allows SPPR 2');
is(Plugins::MarantzDenonAVRManager::Plugin::_formatRoomPresetCmd('PSDIRAC 1'), 'PSDIRAC 1', '_formatRoomPresetCmd allows PSDIRAC 1');
is(Plugins::MarantzDenonAVRManager::Plugin::_formatRoomPresetCmd('PSMULTEQ:AUDYSSEY'), 'PSMULTEQ:AUDYSSEY', '_formatRoomPresetCmd allows PSMULTEQ:AUDYSSEY');
is(Plugins::MarantzDenonAVRManager::Plugin::_formatRoomPresetCmd('PSDYNVOL LIT'), 'PSDYNVOL LIT', '_formatRoomPresetCmd allows PSDYNVOL LIT');
is(Plugins::MarantzDenonAVRManager::Plugin::_formatRoomPresetCmd("PSDIRAC 1\r\nPWSTANDBY"), '', '_formatRoomPresetCmd rejects CRLF injection');
is(Plugins::MarantzDenonAVRManager::Plugin::_formatRoomPresetCmd('PWSTANDBY'), '', '_formatRoomPresetCmd rejects non-preset command PWSTANDBY');
is(Plugins::MarantzDenonAVRManager::Plugin::_formatRoomPresetCmd('SIUSB'), '', '_formatRoomPresetCmd rejects non-preset command SIUSB');

is(Plugins::MarantzDenonAVRManager::Plugin::_formatSoundModeCmd('MCH STEREO'), 'MSMCH STEREO', '_formatSoundModeCmd allows MCH STEREO');
is(Plugins::MarantzDenonAVRManager::Plugin::_formatSoundModeCmd("STEREO\r\nPWSTANDBY"), '', '_formatSoundModeCmd rejects CRLF injection');
is(Plugins::MarantzDenonAVRManager::Plugin::_formatSoundModeCmd('STEREO;PWSTANDBY'), '', '_formatSoundModeCmd rejects semicolon');

is(Plugins::MarantzDenonAVRManager::Plugin::_sendTelnetRaw(1, "PWON\r\nSIUSB"), 0, '_sendTelnetRaw refuses payload with CRLF');

# 7. Settings::_sanitizeSubmittedParams enforces control-char stripping & whitelists
my $bad_params = {
    pref_room_preset_z1      => "PSDIRAC 1\r\nPWSTANDBY",
    pref_sound_mode_z1       => "STEREO\r\nPWSTANDBY",
    pref_custom_names        => "CBL=TV\r\nBAD=1",
    pref_hidden_sources      => "AUX1;\nAUX2",
    pref_extra_sources_z1  => '[{"mac":"aa:bb:cc:dd:ee:01","source":"SICBL/SAT","room_preset":"PWSTANDBY"}]',
};
Plugins::MarantzDenonAVRManager::Settings::_sanitizeSubmittedParams($bad_params);
is($bad_params->{pref_room_preset_z1}, '', '_sanitizeSubmittedParams clears injected room_preset_z1');
is($bad_params->{pref_sound_mode_z1}, '', '_sanitizeSubmittedParams clears injected sound_mode_z1');
ok($bad_params->{pref_custom_names} !~ /[\r\n]/, '_sanitizeSubmittedParams strips CRLF from custom_names');
ok($bad_params->{pref_hidden_sources} !~ /[\r\n]/, '_sanitizeSubmittedParams strips CRLF from hidden_sources');
ok($bad_params->{pref_extra_sources_z1} !~ /PWSTANDBY/, '_sanitizeSubmittedParams strips non-whitelisted room_preset in player binding JSON');

print "1..$test_num\n";
exit($failures ? 1 : 0);
