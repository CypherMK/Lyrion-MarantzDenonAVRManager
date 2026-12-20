use strict;
use warnings;
use Cwd qw(abs_path);

my $test_num = 0;
my $failures = 0;

sub ok {
    my ($cond, $desc) = @_;
    $test_num++;
    if ($cond) {
        print "ok $test_num - $desc\n";
        return 1;
    } else {
        $failures++;
        print "not ok $test_num - $desc\n";
        return 0;
    }
}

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

my $script_dir  = abs_path($0);
$script_dir     =~ s{/[^/]+$}{};
my $plugin_root = abs_path("$script_dir/..");
unshift @INC, $plugin_root;

our %MOCK_PREFS;
our %MOCK_CLIENT_PREFS;
our @MOCK_CLIENTS;
our @HTTP_REQUESTS;
our @WEB_PAGES;
our @WEB_LINKS;
our @CLI_DISPATCHES;
our @JIVE_MENUS;

BEGIN {
    $INC{'Slim/Plugin/Base.pm'} = __FILE__;
    package Slim::Plugin::Base;
    sub initPlugin {}

    $INC{'Slim/Web/Settings.pm'} = __FILE__;
    package Slim::Web::Settings;
    sub new { bless {}, shift }
    sub handler { return {} }

    $INC{'Slim/Web/HTTP.pm'} = __FILE__;
    package Slim::Web::HTTP;
    sub filltemplatefile { return "RENDERED"; }

    $INC{'Slim/Web/Pages.pm'} = __FILE__;
    package Slim::Web::Pages;
    sub addPageFunction {
        my ($cls, $path, $fn) = @_;
        push @main::WEB_PAGES, { path => $path, fn => $fn };
    }
    sub addPageLinks {
        my ($cls, $cat, $links) = @_;
        push @main::WEB_LINKS, { category => $cat, links => $links };
    }

    $INC{'Slim/Control/Request.pm'} = __FILE__;
    package Slim::Control::Request;
    sub subscribe {}
    sub executeRequest { return undef; }
    sub addDispatch {
        my ($cmd, $spec) = @_;
        push @main::CLI_DISPATCHES, { cmd => $cmd, spec => $spec };
    }

    $INC{'Slim/Control/Jive.pm'} = __FILE__;
    package Slim::Control::Jive;
    sub registerPluginMenu {
        my ($items, $node) = @_;
        push @main::JIVE_MENUS, { items => $items, node => $node };
    }

    $INC{'Slim/Utils/Strings.pm'} = __FILE__;
    package Slim::Utils::Strings;
    use Exporter 'import';
    our @EXPORT_OK = qw(string);
    sub string { return shift; }

    $INC{'Slim/Utils/Log.pm'} = __FILE__;
    package Slim::Utils::Log;
    sub addLogCategory { return bless {}, 'Mock::Logger'; }
    sub logger { return bless {}, 'Mock::Logger'; }
    package Mock::Logger;
    sub is_debug { 0 }
    sub is_info  { 0 }
    sub debug {}
    sub info  {}
    sub warn  {}
    sub error {}

    $INC{'Slim/Utils/Prefs.pm'} = __FILE__;
    package Slim::Utils::Prefs;
    use Exporter 'import';
    our @EXPORT = qw(preferences);
    sub preferences { my $ns = shift || ''; return bless { ns => $ns }, 'Mock::Prefs'; }
    package Mock::Prefs;
    sub client {
        my ($self, $client) = @_;
        my $id = $client ? $client->id : '';
        return bless { ns => $self->{ns}, id => $id }, 'Mock::ClientPrefs';
    }
    sub init {
        my ($self, $defs) = @_;
        for my $k (keys %$defs) {
            $main::MOCK_PREFS{$k} = $defs->{$k} unless exists $main::MOCK_PREFS{$k};
        }
    }
    sub get { my ($self, $k) = @_; return $main::MOCK_PREFS{$k}; }
    sub set { my ($self, $k, $v) = @_; $main::MOCK_PREFS{$k} = $v; }
    sub setChange {}
    package Mock::ClientPrefs;
    sub get { my ($self, $k) = @_; return $main::MOCK_CLIENT_PREFS{$self->{id}}{$k}; }
    sub set { my ($self, $k, $v) = @_; $main::MOCK_CLIENT_PREFS{$self->{id}}{$k} = $v; }

    $INC{'Slim/Utils/Timers.pm'} = __FILE__;
    package Slim::Utils::Timers;
    sub setTimer {}
    sub killTimers {}

    $INC{'Slim/Player/Client.pm'} = __FILE__;
    package Slim::Player::Client;
    sub clients { return @main::MOCK_CLIENTS; }

    $INC{'Slim/Networking/SimpleAsyncHTTP.pm'} = __FILE__;
    package Slim::Networking::SimpleAsyncHTTP;
    sub new { return bless {}, shift; }
    sub get {
        my ($self, $url) = @_;
        push @main::HTTP_REQUESTS, $url;
        return 1;
    }

    unless (eval { require JSON::XS; 1 } || eval { require JSON; 1 } || eval { require JSON::PP; 1 }) {
        $INC{'JSON/PP.pm'} = __FILE__;
        package JSON::PP;
        sub _enc {
            my $v = shift;
            return 'null' unless defined $v;
            if (ref($v) eq 'HASH') {
                return '{' . join(',', map { _str($_) . ':' . _enc($v->{$_}) } sort keys %$v) . '}';
            }
            if (ref($v) eq 'ARRAY') {
                return '[' . join(',', map { _enc($_) } @$v) . ']';
            }
            return ($v =~ /^-?\d+(?:\.\d+)?$/) ? "$v" : _str($v);
        }
        sub _str {
            my $s = "$_[0]";
            $s =~ s/\\/\\\\/g;
            $s =~ s/"/\\"/g;
            $s =~ s/\n/\\n/g;
            $s =~ s/\r/\\r/g;
            return '"' . $s . '"';
        }
        sub encode_json ($) { return _enc(shift); }
    }
}

package Mock::Client;
sub new {
    my ($cls, %args) = @_;
    return bless {
        id      => $args{id} || 'aa:bb:cc:dd:ee:01',
        name    => $args{name} || 'WiiM Ultra',
        vol     => $args{vol} // 40,
        playing => $args{playing} // 0,
    }, $cls;
}
sub id         { $_[0]->{id} }
sub macAddress { $_[0]->{id} }
sub name       { $_[0]->{name} }
sub isPlaying  { $_[0]->{playing} ? 1 : 0 }
sub isStopped  { $_[0]->{playing} ? 0 : 1 }
sub isPaused   { 0 }
sub volume {
    my ($self, $v) = @_;
    $self->{vol} = $v if defined $v;
    return $self->{vol};
}

package Mock::CliRequest;
sub new {
    my ($cls, %args) = @_;
    return bless {
        client  => $args{client},
        params  => $args{params} || {},
        results => {},
        loops   => {},
        done    => 0,
    }, $cls;
}
sub client      { $_[0]->{client} }
sub getParam    { $_[0]->{params}{$_[1]} }
sub addResult   { $_[0]->{results}{$_[1]} = $_[2]; }
sub result      { $_[0]->{results}{$_[1]} }
sub addResultLoop {
    my ($self, $loop, $idx, $k, $v) = @_;
    $self->{loops}{$loop}[$idx]{$k} = $v;
}
sub setResultLoopHash {
    my ($self, $loop, $idx, $hash) = @_;
    $self->{loops}{$loop}[$idx] = $hash;
}
sub loop_items  { $_[0]->{loops}{$_[1]} || [] }
sub setStatusDone { $_[0]->{done} = 1; }
sub is_done     { $_[0]->{done} }

package main;
require MarantzDenonAVRManager::Plugin;
require MarantzDenonAVRManager::Settings;
require MarantzDenonAVRManager::Control;
$INC{'Plugins/MarantzDenonAVRManager/Plugin.pm'}   = "$plugin_root/MarantzDenonAVRManager/Plugin.pm";
$INC{'Plugins/MarantzDenonAVRManager/Settings.pm'} = "$plugin_root/MarantzDenonAVRManager/Settings.pm";
$INC{'Plugins/MarantzDenonAVRManager/Control.pm'}  = "$plugin_root/MarantzDenonAVRManager/Control.pm";

# 1. Pure dB <-> AVR raw code conversion tests
{
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('50'),  0,     'parseChannelVolumeRaw 50 -> 0');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('48'), -2,     'parseChannelVolumeRaw 48 -> -2');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('53'),  3,     'parseChannelVolumeRaw 53 -> +3');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('505'), 0.5,   'parseChannelVolumeRaw 505 -> +0.5');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('495'), -0.5,  'parseChannelVolumeRaw 495 -> -0.5');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('385'), -11.5, 'parseChannelVolumeRaw 385 -> -11.5');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('615'), 11.5,  'parseChannelVolumeRaw 615 -> +11.5');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('500'), 0,     'parseChannelVolumeRaw 500 -> 0');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('99'),  12,    'parseChannelVolumeRaw clamps high to +12');
    is(Plugins::MarantzDenonAVRManager::Plugin::parseChannelVolumeRaw('20'), -12,    'parseChannelVolumeRaw clamps low to -12');

    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeRaw(0),     '50',  'formatChannelVolumeRaw 0 -> 50');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeRaw(-2),    '48',  'formatChannelVolumeRaw -2 -> 48');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeRaw(3),     '53',  'formatChannelVolumeRaw +3 -> 53');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeRaw(0.5),   '505', 'formatChannelVolumeRaw +0.5 -> 505');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeRaw(-0.5),  '495', 'formatChannelVolumeRaw -0.5 -> 495');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeRaw(-11.5), '385', 'formatChannelVolumeRaw -11.5 -> 385');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeRaw(15),    '62',  'formatChannelVolumeRaw clamps +15 -> 62');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeRaw(-15),   '38',  'formatChannelVolumeRaw clamps -15 -> 38');

    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeDb(0),     '0 dB',     'formatChannelVolumeDb 0 -> 0 dB');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeDb(1),     '+1 dB',    'formatChannelVolumeDb +1 -> +1 dB');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeDb(-2),    '-2 dB',    'formatChannelVolumeDb -2 -> -2 dB');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeDb(0.5),   '+0.5 dB',  'formatChannelVolumeDb +0.5 -> +0.5 dB');
    is(Plugins::MarantzDenonAVRManager::Plugin::formatChannelVolumeDb(-1.5),  '-1.5 dB',  'formatChannelVolumeDb -1.5 -> -1.5 dB');
}

# 2. Telnet CV? / CVEND dynamic channel discovery & pruning
{
    %MOCK_PREFS = (
        ip           => '192.168.1.100',
        port         => '8080',
        mac_z1       => 'aa:bb:cc:dd:ee:01',
        telnet_enabled => 1,
    );
    my $c1 = Mock::Client->new(id => 'aa:bb:cc:dd:ee:01', name => 'WiiM Ultra');
    @MOCK_CLIENTS = ($c1);

    # Simulate CV? collection state & CV... + CVEND batch
    Plugins::MarantzDenonAVRManager::Plugin::_setTelnetTestConnection(1, \*STDOUT, '192.168.1.100', 23, {
        cv_collecting => { items => [], seen => {}, ts => time() },
    });
    Plugins::MarantzDenonAVRManager::Plugin::_handleTelnetLine(1, 'CVFL 48');
    Plugins::MarantzDenonAVRManager::Plugin::_handleTelnetLine(1, 'CVFR 51');
    Plugins::MarantzDenonAVRManager::Plugin::_handleTelnetLine(1, 'CVC 49');
    Plugins::MarantzDenonAVRManager::Plugin::_handleTelnetLine(1, 'CVSW 53');
    Plugins::MarantzDenonAVRManager::Plugin::_handleTelnetLine(1, 'CVEND');

    my $snap = Plugins::MarantzDenonAVRManager::Plugin::getControlSnapshot(1, 'MV');
    is($snap->{channel_source}, 'avr', 'Snapshot channel_source is avr after CVEND batch');
    is(scalar(@{ $snap->{channels} }), 4, 'Snapshot lists 4 active AVR channels');
    is($snap->{channels}[0]{code}, 'FL',  'Channel 0 is FL');
    is($snap->{channels}[0]{db},   -2,    'FL level is -2 dB');
    is($snap->{channels}[1]{code}, 'FR',  'Channel 1 is FR');
    is($snap->{channels}[1]{db},    1,    'FR level is +1 dB');
    is($snap->{channels}[2]{code}, 'C',   'Channel 2 is C');
    is($snap->{channels}[2]{db},   -1,    'C level is -1 dB');
    is($snap->{channels}[3]{code}, 'SW',  'Channel 3 is SW');
    is($snap->{channels}[3]{db},    3,    'SW level is +3 dB');

    # Switch sound mode to Stereo -> new CV? batch drops Center/Surround
    my $st = Plugins::MarantzDenonAVRManager::Plugin::_getTelnetTestState(1);
    $st->{cv_collecting} = { items => [], seen => {}, ts => time() };
    Plugins::MarantzDenonAVRManager::Plugin::_handleTelnetLine(1, 'CVFL 485');
    Plugins::MarantzDenonAVRManager::Plugin::_handleTelnetLine(1, 'CVFR 505');
    Plugins::MarantzDenonAVRManager::Plugin::_handleTelnetLine(1, 'CVEND');

    my $snap2 = Plugins::MarantzDenonAVRManager::Plugin::getControlSnapshot(1, 'MV');
    is(scalar(@{ $snap2->{channels} }), 2, 'New CVEND batch prunes inactive channels dynamically');
    is($snap2->{channels}[0]{db}, -1.5, 'Half-dB reading 485 parsed as -1.5');
    is($snap2->{channels}[1]{db},  0.5, 'Half-dB reading 505 parsed as +0.5');

    Plugins::MarantzDenonAVRManager::Plugin::_setTelnetTestConnection(1, undef);
}

# 3. dispatchControlCommand channellevel actions (absolute, step, UP/DOWN, reset, Z2 guard)
{
    @HTTP_REQUESTS = ();
    my $res1 = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'MV', 'channellevel', 'FL:+0.5');
    ok($res1->{ok}, 'dispatchControlCommand accepts FL:+0.5 on MV');
    is($res1->{command}, 'CVFL 505', 'FL:+0.5 produces CVFL 505');
    ok(scalar(grep { $_ =~ /CVFL%20505/ } @HTTP_REQUESTS) >= 1, 'HTTP dispatch URL contains CVFL%20505');

    my $res2 = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'MV', 'channellevel', 'FL:step:+0.5');
    is($res2->{command}, 'CVFL 51', 'Stepping +0.5 from +0.5 produces CVFL 51 (+1 dB)');

    my $res3 = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'MV', 'channellevel', 'FL:DOWN');
    is($res3->{command}, 'CVFL 505', 'FL:DOWN steps down by 0.5 dB to CVFL 505');

    my $res_reset = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'MV', 'channellevel', 'reset');
    is($res_reset->{command}, 'CVZRL', 'Reset sends CVZRL');
    my ($fl) = grep { $_->{code} eq 'FL' } @{ $res_reset->{snapshot}{channels} };
    is($fl->{db}, 0, 'Reset zeroes channel state in snapshot');

    my $res_z2 = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'Z2', 'channellevel', 'FL:0');
    is($res_z2->{ok}, 0, 'Channel levels rejected on Zone 2');
}

# 4. Jive menu integration
{
    my $req_root = Mock::CliRequest->new(params => { rec => 1, zone => 'MV', level => 'root' });
    Plugins::MarantzDenonAVRManager::Control::jiveMenu($req_root);
    ok(scalar(grep { ($_->{actions}{go}{params}{level} || '') eq 'channels' } @{ $req_root->loop_items('item_loop') }) == 1,
        'Jive root menu on MV includes Channel Level Adjustment submenu');

    my $req_ch = Mock::CliRequest->new(params => { rec => 1, zone => 'MV', level => 'channels' });
    Plugins::MarantzDenonAVRManager::Control::jiveMenu($req_ch);
    my $ch_items = $req_ch->loop_items('item_loop');
    ok(scalar(@$ch_items) >= 4, 'Jive channels submenu lists mode, channels, and reset');
    ok(scalar(grep { ($_->{actions}{go}{params}{level} || '') eq 'channel_edit' } @$ch_items) >= 2,
        'Jive channels submenu items open channel_edit');

    my $req_edit = Mock::CliRequest->new(params => { rec => 1, zone => 'MV', level => 'channel_edit', ch => 'FL' });
    Plugins::MarantzDenonAVRManager::Control::jiveMenu($req_edit);
    my $edit_items = $req_edit->loop_items('item_loop');
    ok(scalar(grep { ($_->{text} || '') eq '+0.5 dB' } @$edit_items) == 1, 'Jive channel_edit includes +0.5 dB');
    ok(scalar(grep { ($_->{text} || '') eq '-0.5 dB' } @$edit_items) == 1, 'Jive channel_edit includes -0.5 dB');
    ok(scalar(grep { ($_->{actions}{do}{cmd}[3] || '') eq 'FL:step:+0.5' } @$edit_items) == 1,
        'Jive +0.5 dB action targets FL:step:+0.5');
}

# 5. control.html & strings.txt checks
{
    open my $cfh, '<', "$plugin_root/MarantzDenonAVRManager/HTML/EN/plugins/MarantzDenonAVRManager/control.html"
        or die "Cannot read control.html: $!";
    local $/;
    my $html = <$cfh>;
    close $cfh;

    ok($html =~ /id="ctrl_channels_view"/,      'control.html defines #ctrl_channels_view subscreen');
    ok($html =~ /id="btn_open_channels"/,       'control.html adds Channel Levels button');
    ok($html =~ /id="btn_ch_back"/,             'control.html adds back button in subscreen');
    ok($html =~ /slider\.step\s*=\s*'0\.5'/,    'control.html sets 0.5 dB step on channel sliders');
    ok($html =~ /slider\.min\s*=\s*'-12'/,      'control.html sets -12 dB minimum');
    ok($html =~ /slider\.max\s*=\s*'12'/,       'control.html sets +12 dB maximum');
    ok($html =~ /channelDragTimers/,            'control.html cleans up channelDragTimers on unload');
    ok($html !~ /[\x80-\xFF]/,              'control.html stays pure ASCII so Lyrion TT cannot mojibake UTF-8');

    open my $sfh, '<', "$plugin_root/MarantzDenonAVRManager/strings.txt"
        or die "Cannot read strings.txt: $!";
    my $stxt = <$sfh>;
    close $sfh;

    ok($stxt =~ /PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_CHANNELS\s+EN\t/, 'strings.txt has CONTROL_CHANNELS EN');
    ok($stxt =~ /PLUGIN_MARANTZDENONAVRMANAGER_CH_FL\s+EN\t/,          'strings.txt has CH_FL EN');
    ok($stxt =~ /PLUGIN_MARANTZDENONAVRMANAGER_CH_FL[\s\S]*?NL\t/,     'strings.txt has CH_FL NL');
    ok($stxt =~ /PLUGIN_MARANTZDENONAVRMANAGER_CH_SW[\s\S]*?IT\t/,     'strings.txt has CH_SW IT');
}

print "1..$test_num\n";
exit($failures ? 1 : 0);
