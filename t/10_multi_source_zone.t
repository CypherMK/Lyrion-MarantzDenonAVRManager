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
our @TEMPLATE_CALLS;
our @MATERIAL_ACTIONS;
our @TIMERS;

BEGIN {
    $INC{'Slim/Plugin/Base.pm'} = __FILE__;
    package Slim::Plugin::Base;
    sub initPlugin {}

    $INC{'Slim/Web/Settings.pm'} = __FILE__;
    package Slim::Web::Settings;
    sub new { bless {}, shift }
    sub name {}
    sub handler { return {} }

    $INC{'Slim/Web/HTTP.pm'} = __FILE__;
    package Slim::Web::HTTP;
    sub filltemplatefile {
        my ($tpl, $params) = @_;
        push @main::TEMPLATE_CALLS, { template => $tpl, params => $params };
        return "RENDERED:$tpl";
    }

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
    sub addDispatch {
        my ($args, $cb) = @_;
        push @main::CLI_DISPATCHES, { args => $args, cb => $cb };
    }
    sub executeRequest {
        my ($cls, $client, $cmd) = @_;
        if ($cmd && ref($cmd) eq 'ARRAY' && $cmd->[0] eq 'material-skin' && $cmd->[1] eq 'add-action') {
            push @main::MATERIAL_ACTIONS, $cmd;
        }
        return undef;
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
    sub setTimer {
        my ($obj, $when, $cb, @args) = @_;
        push @main::TIMERS, { obj => $obj, when => $when, cb => $cb, args => \@args };
    }
    sub killTimers {}

    $INC{'Slim/Player/Client.pm'} = __FILE__;
    package Slim::Player::Client;
    sub clients { return @main::MOCK_CLIENTS; }

    $INC{'Plugins/MaterialSkin/Plugin.pm'} = __FILE__;
    package Plugins::MaterialSkin::Plugin;
    sub registerCustomAction {
        my ($target, $spec) = @_;
        push @main::MATERIAL_ACTIONS, { target => $target, spec => $spec };
    }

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
        sub new { bless {}, shift }
        sub utf8 { $_[0] }
        sub _enc {
            my $v = shift;
            return 'null' unless defined $v;
            if (ref($v) eq 'ARRAY') { return '[' . join(',', map { _enc($_) } @$v) . ']'; }
            if (ref($v) eq 'HASH') {
                return '{' . join(',', map {
                    (my $k = $_) =~ s/"/\\"/g;
                    '"' . $k . '":' . _enc($v->{$_});
                } sort keys %$v) . '}';
            }
            if ($v =~ /^-?\d+(?:\.\d+)?$/ && $v !~ /^0\d/) { return $v; }
            (my $s = "$v") =~ s/\\/\\\\/g;
            $s =~ s/"/\\"/g;
            $s =~ s/\n/\\n/g;
            $s =~ s/\r/\\r/g;
            return '"' . $s . '"';
        }
        sub encode_json ($) { return _enc(shift); }
        sub _parse_val {
            my ($r) = @_;
            $$r =~ s/^\s+//;
            if ($$r =~ s/^"//) {
                my $out = '';
                while (length($$r)) {
                    my $c = substr($$r, 0, 1, '');
                    if ($c eq '"') { return $out; }
                    if ($c eq '\\') {
                        my $e = substr($$r, 0, 1, '');
                        $out .= ($e eq 'n') ? "\n" : ($e eq 'r') ? "\r" : ($e eq 't') ? "\t" : $e;
                    } else {
                        $out .= $c;
                    }
                }
                die "Unterminated string";
            }
            if ($$r =~ s/^\{//) {
                my %h;
                $$r =~ s/^\s+//;
                return \%h if $$r =~ s/^\}//;
                while (1) {
                    $$r =~ s/^\s+//;
                    die "Expected string key" unless $$r =~ /^"/;
                    my $k = _parse_val($r);
                    $$r =~ s/^\s+//;
                    die "Expected colon" unless $$r =~ s/^://;
                    $h{$k} = _parse_val($r);
                    $$r =~ s/^\s+//;
                    last if $$r =~ s/^\}//;
                    die "Expected comma" unless $$r =~ s/^,//;
                }
                return \%h;
            }
            if ($$r =~ s/^\[//) {
                my @a;
                $$r =~ s/^\s+//;
                return \@a if $$r =~ s/^\]//;
                while (1) {
                    push @a, _parse_val($r);
                    $$r =~ s/^\s+//;
                    last if $$r =~ s/^\]//;
                    die "Expected comma" unless $$r =~ s/^,//;
                }
                return \@a;
            }
            return 1 if $$r =~ s/^true\b//;
            return 0 if $$r =~ s/^false\b//;
            return undef if $$r =~ s/^null\b//;
            return 0 + $1 if $$r =~ s/^(-?\d+(?:\.\d+)?)//;
            die "Invalid JSON token near: $$r";
        }
        sub decode {
            my ($self, $raw) = @_;
            my $copy = $raw;
            my $val = _parse_val(\$copy);
            $copy =~ s/^\s+//;
            die "Trailing data" if length($copy);
            return $val;
        }
        sub decode_json ($) { return __PACKAGE__->new->decode(shift); }
    }
}

package Mock::Client;
sub new {
    my ($cls, %args) = @_;
    return bless {
        id       => $args{id} || 'aa:bb:cc:dd:ee:01',
        name     => $args{name} || 'Player 1',
        vol      => $args{vol} // 40,
        muting   => $args{muting} // 0,
        playing  => $args{playing} // 0,
        paused   => $args{paused} // 0,
        exec_log => [],
    }, $cls;
}
sub id         { $_[0]->{id} }
sub macAddress { $_[0]->{id} }
sub name       { $_[0]->{name} }
sub isPlaying  { $_[0]->{playing} ? 1 : 0 }
sub isPaused   { $_[0]->{paused}  ? 1 : 0 }
sub isStopped  { ($_[0]->{playing} || $_[0]->{paused}) ? 0 : 1 }
sub volume {
    my ($self, $v) = @_;
    $self->{vol} = $v if defined $v;
    return $self->{vol};
}
sub muting {
    my ($self, $m) = @_;
    $self->{muting} = $m if defined $m;
    return $self->{muting};
}
sub execute {
    my ($self, $cmd) = @_;
    push @{ $self->{exec_log} }, $cmd;
    if ($cmd && ref($cmd) eq 'ARRAY') {
        if ($cmd->[0] eq 'pause' && (!defined($cmd->[1]) || $cmd->[1])) {
            $self->{playing} = 0;
            $self->{paused}  = 1;
        } elsif ($cmd->[0] eq 'play' || ($cmd->[0] eq 'pause' && defined($cmd->[1]) && !$cmd->[1])) {
            $self->{playing} = 1;
            $self->{paused}  = 0;
        } elsif ($cmd->[0] eq 'stop') {
            $self->{playing} = 0;
            $self->{paused}  = 0;
        }
    }
}

package Mock::Request;
sub new {
    my ($cls, %args) = @_;
    return bless {
        client  => $args{client},
        cmd     => $args{cmd} || [],
        params  => $args{params} || {},
        results => {},
        loops   => {},
        done    => 0,
    }, $cls;
}
sub client      { $_[0]->{client} }
sub getRequestString { join(' ', @{ $_[0]->{cmd} }) }
sub isCommand {
    my ($self, $spec) = @_;
    my $c = $self->{cmd};
    return 0 unless $c && @$c >= 2;
    for my $i (0 .. $#$spec) {
        my $allowed = $spec->[$i];
        my $got = defined($c->[$i]) ? $c->[$i] : '';
        return 0 unless grep { $_ eq $got } @$allowed;
    }
    return 1;
}
sub isQuery     { 0 }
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

# --------------------------------------------------------------------------
# 1. Settings pref names, sanitization & backup/restore round-trip
# --------------------------------------------------------------------------
{
    my @pnames = Plugins::MarantzDenonAVRManager::Settings->_buildPrefNames();
    for my $k (qw(extra_sources_z1 extra_sources_z2 r2_extra_sources_z1 r2_extra_sources_z2)) {
        ok(scalar(grep { $_ eq $k } @pnames) == 1, "_buildPrefNames includes $k");
    }

    my @ckeys = Plugins::MarantzDenonAVRManager::Plugin::_allChangePrefKeys();
    for my $k (qw(extra_sources_z1 extra_sources_z2 r2_extra_sources_z1 r2_extra_sources_z2)) {
        ok(scalar(grep { $_ eq $k } @ckeys) == 1, "_allChangePrefKeys includes $k");
    }

    my $raw_json = '[{"mac":"AA-BB-CC-DD-EE-02","source":"tv","quick_select":"smart2","sound_mode":"STEREO"},{"mac":"aa:bb:cc:dd:ee:02","source":"cd"},{"mac":"badmac","source":"dvd"},{"mac":"aa:bb:cc:dd:ee:03","source":""}]';
    my $san_z1 = Plugins::MarantzDenonAVRManager::Settings::_sanitizeExtraSourcesParam($raw_json, 'MV');
    ok(scalar($san_z1 =~ /"mac":"aa:bb:cc:dd:ee:02"/), '_sanitizeExtraSourcesParam normalizes MAC case/dashes');
    ok(scalar($san_z1 =~ /"source":"SITV"/), '_sanitizeExtraSourcesParam normalizes Z1 source with SI prefix');
    ok(scalar($san_z1 =~ /"quick_select":"MSSMART2"/), '_sanitizeExtraSourcesParam normalizes Z1 quick_select');
    ok(scalar($san_z1 =~ /"sound_mode":"MSSTEREO"/), '_sanitizeExtraSourcesParam normalizes sound_mode');
    ok(scalar($san_z1 !~ /"source":"SICD"/), '_sanitizeExtraSourcesParam deduplicates repeated MAC');
    ok(scalar($san_z1 !~ /badmac/), '_sanitizeExtraSourcesParam strips invalid MAC');
    ok(scalar($san_z1 =~ /"mac":"aa:bb:cc:dd:ee:03"/), '_sanitizeExtraSourcesParam keeps player with empty zone-fallback source');

    my $san_z2 = Plugins::MarantzDenonAVRManager::Settings::_sanitizeExtraSourcesParam('[{"mac":"aa:bb:cc:dd:ee:04","source":"GAME","quick_select":"MSSMART3","sound_mode":"MSSTEREO"}]', 'Z2');
    ok(scalar($san_z2 =~ /"source":"Z2GAME"/), '_sanitizeExtraSourcesParam normalizes Z2 source with Z2 prefix');
    ok(scalar($san_z2 =~ /"quick_select":"Z2SMART3"/), '_sanitizeExtraSourcesParam normalizes Z2 quick_select');
    ok(scalar($san_z2 =~ /"sound_mode":""/), '_sanitizeExtraSourcesParam clears sound_mode for Zone 2');

    is(Plugins::MarantzDenonAVRManager::Settings::_sanitizeExtraSourcesParam('not-json', 'MV'), '', '_sanitizeExtraSourcesParam returns empty string on invalid JSON');

    %MOCK_PREFS = (
        ip               => '192.168.1.93',
        port             => '8080',
        mac_z1           => 'aa:bb:cc:dd:ee:01',
        source_z1        => 'SICBL/SAT',
        extra_sources_z1 => '[{"mac":"aa:bb:cc:dd:ee:02","source":"SITV","quick_select":"","sound_mode":"MSSTEREO"}]',
        r2_enabled       => 0,
    );
    my $payload = Plugins::MarantzDenonAVRManager::Settings::_buildBackupPayload();
    is($payload->{version}, '2.6.8', 'Backup payload reports version 2.6.8');
    is($payload->{prefs}{extra_sources_z1}, $MOCK_PREFS{extra_sources_z1}, 'Backup payload preserves extra_sources_z1');

    my $backup_json = JSON::PP::encode_json($payload);
    $MOCK_PREFS{extra_sources_z1} = '';
    my $restore_resp = Plugins::MarantzDenonAVRManager::Settings::restoreBackupAjax(undef, { backup_json => $backup_json }, sub { return ${ $_[2] }; });
    ok(scalar($restore_resp =~ /"success"\s*:\s*(?:1|true)/), 'restoreBackupAjax succeeds on v2.6.8 backup');
    ok(scalar($MOCK_PREFS{extra_sources_z1} =~ /aa:bb:cc:dd:ee:02/) && scalar($MOCK_PREFS{extra_sources_z1} =~ /SITV/), 'restoreBackupAjax restores extra_sources_z1');
}

# --------------------------------------------------------------------------
# 2. Zone bindings, primary + extra lookup & R2 isolation
# --------------------------------------------------------------------------
{
    %MOCK_PREFS = (
        ip                  => '192.168.1.93',
        port                => '8080',
        mac_z1              => 'aa:bb:cc:dd:ee:01',
        source_z1           => 'SICBL/SAT',
        quick_select_z1     => '',
        sound_mode_z1       => 'MSMCH STEREO',
        extra_sources_z1    => '[{"mac":"aa:bb:cc:dd:ee:02","source":"SITV","quick_select":"MSSMART2","sound_mode":"MSSTEREO"},{"mac":"aa:bb:cc:dd:ee:03","source":"","quick_select":"","sound_mode":""}]',
        power_on_z1         => 1,
        power_off_z1        => 1,
        idle_delay_z1       => 0,
        sync_volume         => 1,
        max_volume_z1       => 80,
        pause_on_off_or_source_z1 => 1,
        resume_on_source_z1       => 1,
        r2_enabled          => 0,
        r2_mac_z1           => 'aa:bb:cc:dd:ee:02',
        r2_extra_sources_z1 => '[{"mac":"aa:bb:cc:dd:ee:09","source":"SIDVD"}]',
    );

    my $c1 = Mock::Client->new(id => 'aa:bb:cc:dd:ee:01', name => 'WiiM Ultra', vol => 35);
    my $c2 = Mock::Client->new(id => 'aa:bb:cc:dd:ee:02', name => 'OLED TV', vol => 45);
    my $c3 = Mock::Client->new(id => 'aa:bb:cc:dd:ee:03', name => 'Squeezebox Boom', vol => 30);
    my $c9 = Mock::Client->new(id => 'aa:bb:cc:dd:ee:09', name => 'R2 Disabled Player', vol => 30);
    @MOCK_CLIENTS = ($c1, $c2, $c3, $c9);

    my $bindings = Plugins::MarantzDenonAVRManager::Plugin::getZoneBindings(1, 'MV');
    is(scalar(@$bindings), 3, 'getZoneBindings returns 1 primary + 2 extra bindings');
    is($bindings->[0]{display_mac}, 'aa:bb:cc:dd:ee:01', 'Primary player is first binding');
    is($bindings->[1]{source}, 'SITV', 'Extra player 2 uses custom SITV source');
    is($bindings->[2]{source}, 'SICBL/SAT', 'Extra player 3 falls back to zone source SICBL/SAT');
    is($bindings->[2]{has_custom_source}, 0, 'Extra player 3 has_custom_source=0');

    my ($r2_rec, $r2_z) = Plugins::MarantzDenonAVRManager::Plugin::getClientBinding($c9);
    ok(!defined($r2_rec), 'Disabled Receiver 2 binding ignored for R2 player');

    my $det2 = Plugins::MarantzDenonAVRManager::Plugin::getClientBindingDetails($c2);
    is($det2->{rec}, 1, 'getClientBindingDetails resolves R1 for extra player 2');
    is($det2->{zone}, 'MV', 'getClientBindingDetails resolves MV for extra player 2');
    is($det2->{source}, 'SITV', 'getClientBindingDetails returns custom SITV source');
    is($det2->{sound_mode}, 'MSSTEREO', 'getClientBindingDetails returns custom MSSTEREO sound_mode');

    # ----------------------------------------------------------------------
    # 3. Last-Play-Wins: Player 2 starts playing -> switches source & auto-pauses Player 1
    # ----------------------------------------------------------------------
    @HTTP_REQUESTS = ();
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $c1, {
        power  => 'ON',
        input  => 'CBL/SAT',
        volume => 35,
    }, 'http');

    $c1->{playing} = 1;
    $c1->{paused}  = 0;
    $c2->{playing} = 1;
    $c2->{paused}  = 0;

    Plugins::MarantzDenonAVRManager::Plugin::playTriggerCallback(
        Mock::Request->new(client => $c2, cmd => ['play'])
    );

    is($c1->isPlaying(), 0, 'Sibling Player 1 auto-paused when Player 2 starts playing in same zone');
    is($c1->isPaused(),  1, 'Sibling Player 1 marked paused');
    is(
        Plugins::MarantzDenonAVRManager::Plugin::_isClientActiveForZone(1, 'MV', $c2),
        1,
        'Player 2 is now active player for R1 MV'
    );
    is(
        Plugins::MarantzDenonAVRManager::Plugin::_isClientActiveForZone(1, 'MV', $c1),
        0,
        'Player 1 is no longer active player for R1 MV'
    );
    ok(scalar(grep { $_ =~ /MSSMART2/ } @HTTP_REQUESTS) >= 1, 'Player 2 Quick/Smart Select MSSMART2 dispatched');

    # ----------------------------------------------------------------------
    # 4. Active-player guard on volumeCallback & mutingCallback
    # ----------------------------------------------------------------------
    @HTTP_REQUESTS = ();
    $c1->volume(55);
    Plugins::MarantzDenonAVRManager::Plugin::volumeCallback(
        Mock::Request->new(client => $c1, cmd => ['mixer', 'volume'], params => { _newvalue => 55 })
    );
    ok(scalar(grep { $_ =~ /MV55/ } @HTTP_REQUESTS) == 0, 'Inactive sibling Player 1 volume change is suppressed');

    $c2->volume(48);
    Plugins::MarantzDenonAVRManager::Plugin::volumeCallback(
        Mock::Request->new(client => $c2, cmd => ['mixer', 'volume'], params => { _newvalue => 48 })
    );
    ok(scalar(grep { $_ =~ /MV48/ } @HTTP_REQUESTS) >= 1, 'Active Player 2 volume change pushes MV48 to AVR');

    @HTTP_REQUESTS = ();
    $c1->muting(1);
    Plugins::MarantzDenonAVRManager::Plugin::mutingCallback(
        Mock::Request->new(client => $c1, cmd => ['mixer', 'muting'], params => { _newvalue => 1 })
    );
    ok(scalar(grep { $_ =~ /MUON/ } @HTTP_REQUESTS) == 0, 'Inactive sibling Player 1 mute change is suppressed');

    $c2->muting(1);
    Plugins::MarantzDenonAVRManager::Plugin::mutingCallback(
        Mock::Request->new(client => $c2, cmd => ['mixer', 'muting'], params => { _newvalue => 1 })
    );
    ok(scalar(grep { $_ =~ /MUON/ } @HTTP_REQUESTS) >= 1, 'Active Player 2 mute change pushes MUON to AVR');

    # ----------------------------------------------------------------------
    # 5. Multi-player idle power-off protection
    # ----------------------------------------------------------------------
    @HTTP_REQUESTS = ();
    $c1->{playing} = 0;
    $c2->{playing} = 1;
    Plugins::MarantzDenonAVRManager::Plugin::_executeIdlePowerOff(1, 'MV', $c1, 5);
    ok(scalar(grep { $_ =~ /ZMOFF|PWSTANDBY/ } @HTTP_REQUESTS) == 0, 'Idle power-off aborts if sibling Player 2 is still playing');

    # Even if Player 2 stopped, if AVR is on external unrelated source PHONO, abort power-off
    $c2->{playing} = 0;
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $c2, {
        power => 'ON',
        input => 'PHONO',
    }, 'http');
    @HTTP_REQUESTS = ();
    Plugins::MarantzDenonAVRManager::Plugin::_executeIdlePowerOff(1, 'MV', $c2, 5);
    ok(scalar(grep { $_ =~ /ZMOFF|PWSTANDBY/ } @HTTP_REQUESTS) == 0, 'Idle power-off aborts when AVR input is external PHONO');

    # ----------------------------------------------------------------------
    # 6. AVR manual input switch between Zone sources -> fail-safe auto-pause / auto-resume
    # ----------------------------------------------------------------------
    Plugins::MarantzDenonAVRManager::Plugin::_resetTestPowerDebounce('1:MV');
    $c1->{playing} = 0;
    $c1->{paused}  = 1;
    $c2->{playing} = 1;
    $c2->{paused}  = 0;
    for (1 .. 3) {
        Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', undef, {
            power => 'ON',
            input => 'CBL/SAT',
        }, 'http');
    }
    is($c2->isPlaying(), 0, 'Switching AVR back to CBL/SAT auto-pauses Player 2 (bound to TV)');
    is($c1->isPlaying(), 1, 'Switching AVR back to CBL/SAT auto-resumes paused Player 1');
    is(
        Plugins::MarantzDenonAVRManager::Plugin::_isClientActiveForZone(1, 'MV', $c1),
        1,
        'Switching AVR input to CBL/SAT activates matching Player 1'
    );

    # ----------------------------------------------------------------------
    # 7. Control snapshot, activate_player, Material actions & Jive menu
    # ----------------------------------------------------------------------
    my $snap = Plugins::MarantzDenonAVRManager::Plugin::getControlSnapshot(1, 'MV');
    ok(ref($snap->{zone_players}) eq 'ARRAY' && scalar(@{ $snap->{zone_players} }) == 3, 'getControlSnapshot includes 3 zone_players');
    is($snap->{client_id}, 'aabbccddee01', 'Snapshot client_id is Player 1');

    @HTTP_REQUESTS = ();
    my $act_res = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'MV', 'activate_player', 'aa:bb:cc:dd:ee:02');
    is($act_res->{ok}, 1, 'dispatchControlCommand activate_player succeeds');
    is($c1->isPlaying(), 0, 'activate_player auto-pauses playing sibling Player 1');
    is(
        Plugins::MarantzDenonAVRManager::Plugin::_isClientActiveForZone(1, 'MV', $c2),
        1,
        'activate_player switches active player to Player 2'
    );
    ok(scalar(grep { $_ =~ /MSSMART2/ } @HTTP_REQUESTS) >= 1, 'activate_player dispatches Player 2 Quick/Smart Select');

    @MATERIAL_ACTIONS = ();
    Plugins::MarantzDenonAVRManager::Control::refreshMaterialActions();
    my @reg_macs = map { $_->{target} } @MATERIAL_ACTIONS;
    ok(scalar(grep { $_ eq 'aa:bb:cc:dd:ee:01' } @reg_macs) >= 1, 'registerMaterialActions registers primary MAC');
    ok(scalar(grep { $_ eq 'aa:bb:cc:dd:ee:02' } @reg_macs) >= 1, 'registerMaterialActions registers extra MAC 2');
    ok(scalar(grep { $_ eq 'aa:bb:cc:dd:ee:03' } @reg_macs) >= 1, 'registerMaterialActions registers extra MAC 3');

    my $root_req = Mock::Request->new(client => $c2, params => { rec => 1, zone => 'MV', level => 'root' });
    Plugins::MarantzDenonAVRManager::Control::jiveMenu($root_req);
    my $root_items = $root_req->loop_items('item_loop');
    ok(scalar(grep { ($_->{actions}{go}{params}{level} || '') eq 'players' } @$root_items) == 1, 'jiveMenu root includes players submenu when >1 bound players');

    my $pl_req = Mock::Request->new(client => $c2, params => { rec => 1, zone => 'MV', level => 'players' });
    Plugins::MarantzDenonAVRManager::Control::jiveMenu($pl_req);
    my $pl_items = $pl_req->loop_items('item_loop');
    is(scalar(@$pl_items), 3, 'jiveMenu players submenu lists all 3 zone players');
    ok(($pl_items->[1]{text} || '') =~ /^\*\s+OLED TV/, 'Active Player 2 is starred in jiveMenu players');
}

# --------------------------------------------------------------------------
# 7b. Full 22-option per-player sanitization, inheritance & runtime overrides
# --------------------------------------------------------------------------
{
    my $full_json = JSON::PP::encode_json([
        {
            mac                    => 'AA-BB-CC-DD-EE-02',
            source                 => 'tv',
            quick_select           => 'SMART2',
            sound_mode             => 'STEREO',
            room_preset            => 'SPPR 2',
            power_on               => '0',
            startup_delay          => '22.5',
            set_sound_mode_on_power => 1,
            set_room_preset_on_power => 1,
            play_playlist_on_power => '1',
            playlist_type          => 'dynamic',
            playlist               => 'My Playlist',
            dynamic_playlist       => 'dpl_test',
            shuffle                => '1',
            play_only_if_empty     => '1',
            pause_on_off_or_source => '0',
            resume_on_source       => '1',
            power_off_on_standby   => '0',
            power_off_on_idle      => '1',
            idle_timeout           => '250',
            set_volume_on_power    => '1',
            power_volume           => '110',
            max_volume             => '55',
        },
        {
            mac    => 'aa:bb:cc:dd:ee:03',
            source => 'PHONO',
        },
    ]);

    my $san_mv = Plugins::MarantzDenonAVRManager::Settings::_sanitizeExtraSourcesParam($full_json, 'MV');
    my $parsed_mv = Plugins::MarantzDenonAVRManager::Plugin::parseExtraZoneSources($san_mv, 'MV');
    is(scalar(@$parsed_mv), 2, 'Full 22-option sanitization keeps both extra players');

    my $p2 = $parsed_mv->[0];
    is($p2->{source}, 'SITV', 'Player 2 source sanitized to SITV');
    is($p2->{room_preset}, 'SPPR 2', 'Player 2 room_preset preserved on MV');
    is($p2->{power_on}, '0', 'Player 2 explicit power_on=0 preserved (not lost to zone default)');
    is($p2->{startup_delay}, '15', 'Player 2 startup_delay clamped to max 15');
    is($p2->{idle_timeout}, '180', 'Player 2 idle_timeout clamped to max 180');
    is($p2->{power_volume}, '98', 'Player 2 power_volume clamped to max 98');
    is($p2->{max_volume}, '55', 'Player 2 max_volume stored as 55');
    is($p2->{playlist_type}, 'dynamic', 'Player 2 playlist_type stored as dynamic');
    is($p2->{dynamic_playlist}, 'dpl_test', 'Player 2 dynamic_playlist stored');
    is($p2->{pause_on_off_or_source}, '0', 'Player 2 explicit pause_on_off_or_source=0 preserved');
    is($p2->{power_off_on_standby}, '0', 'Player 2 explicit power_off_on_standby=0 preserved');
    is($p2->{set_room_preset_on_power}, '1', 'Player 2 set_room_preset_on_power=1 preserved');
    is($p2->{set_volume_on_power}, '1', 'Player 2 set_volume_on_power=1 preserved');

    my $p3 = $parsed_mv->[1];
    is($p3->{max_volume}, undef, 'Player 3 omitted max_volume stays undef to inherit zone default');
    is($p3->{power_on}, undef, 'Player 3 omitted power_on stays undef to inherit zone default');

    my $san_z2 = Plugins::MarantzDenonAVRManager::Settings::_sanitizeExtraSourcesParam($full_json, 'Z2');
    my $parsed_z2 = Plugins::MarantzDenonAVRManager::Plugin::parseExtraZoneSources($san_z2, 'Z2');
    is($parsed_z2->[0]{source}, 'Z2TV', 'Zone 2 sanitization prefixes Z2TV');
    is($parsed_z2->[0]{room_preset}, undef, 'Zone 2 strips MV-only room_preset');
    is($parsed_z2->[0]{set_room_preset_on_power}, undef, 'Zone 2 strips MV-only set_room_preset_on_power');

    # Runtime overrides check
    %MOCK_PREFS = (
        ip                        => '192.168.1.93',
        port                      => '8080',
        sync_volume               => 1,
        mac_z1                    => 'aa:bb:cc:dd:ee:01',
        source_z1                 => 'SICBL/SAT',
        sound_mode_z1             => 'MSMCH STEREO',
        power_on_z1               => 1,
        max_volume_z1             => '80',
        power_off_on_standby_z1   => 1,
        pause_on_off_or_source_z1 => 1,
        set_volume_on_power_z1    => 0,
        power_volume_z1           => '40',
        idle_timeout_z1           => '10',
        extra_sources_z1          => JSON::PP::encode_json([
            {
                mac                      => 'aa:bb:cc:dd:ee:02',
                source                   => 'SITV',
                sound_mode               => 'MSSTEREO',
                room_preset              => 'SPPR 2',
                power_on                 => '1',
                set_sound_mode_on_power  => '1',
                set_room_preset_on_power => '1',
                pause_on_off_or_source   => '0',
                power_off_on_standby     => '0',
                idle_timeout             => '25',
                set_volume_on_power      => '1',
                power_volume             => '46',
                max_volume               => '50',
            },
            {
                mac    => 'aa:bb:cc:dd:ee:03',
                source => 'SIPHONO',
            },
        ]),
    );

    my $c1 = Mock::Client->new(id => 'aa:bb:cc:dd:ee:01', name => 'WiiM Ultra', vol => 35);
    my $c2 = Mock::Client->new(id => 'aa:bb:cc:dd:ee:02', name => 'OLED TV Streamer', vol => 45);
    my $c3 = Mock::Client->new(id => 'aa:bb:cc:dd:ee:03', name => 'Phono ADC', vol => 30);
    $_->{playing} = 0 for ($c1, $c2, $c3);
    $_->{paused}  = 0 for ($c1, $c2, $c3);
    $_->{power}   = 1 for ($c1, $c2, $c3);
    @MOCK_CLIENTS = ($c1, $c2, $c3);

    my $rec1 = 1;
    is(Plugins::MarantzDenonAVRManager::Plugin::_getClientZonePref($rec1, 'MV', $c2, 'max_volume'), '50', '_getClientZonePref returns Player 2 max_volume override (50)');
    is(Plugins::MarantzDenonAVRManager::Plugin::_getClientZonePref($rec1, 'MV', $c3, 'max_volume'), '80', '_getClientZonePref falls back to zone default max_volume (80) for Player 3');
    is(Plugins::MarantzDenonAVRManager::Plugin::_getClientZonePref($rec1, 'MV', $c2, 'idle_timeout'), '25', '_getClientZonePref returns Player 2 idle_timeout override (25)');
    is(Plugins::MarantzDenonAVRManager::Plugin::_getClientZonePref($rec1, 'MV', $c2, 'pause_on_off_or_source'), '0', '_getClientZonePref returns Player 2 pause_on_off_or_source=0');

    # Player 2 max_volume=50 clamps volumeCallback to MV50
    Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'MV', 'activate_player', 'aa:bb:cc:dd:ee:02');
    @HTTP_REQUESTS = ();
    $c2->volume(75);
    Plugins::MarantzDenonAVRManager::Plugin::volumeCallback(
        Mock::Request->new(client => $c2, cmd => ['mixer', 'volume'], params => { _newvalue => 75 })
    );
    ok(scalar(grep { $_ =~ /MV50/ } @HTTP_REQUESTS) >= 1 && scalar(grep { $_ =~ /MV75/ } @HTTP_REQUESTS) == 0, 'Player 2 volume clamped to per-player max_volume=50');

    # Player 2 power_off_on_standby=0 prevents AVR standby when Player 2 powers off
    @HTTP_REQUESTS = ();
    $c2->{power} = 0;
    Plugins::MarantzDenonAVRManager::Plugin::playbackCallback(
        Mock::Request->new(client => $c2, cmd => ['power'], params => { _newvalue => 0 })
    );
    ok(scalar(grep { $_ =~ /ZMOFF|PWSTANDBY/ } @HTTP_REQUESTS) == 0, 'Player 2 power_off_on_standby=0 prevents AVR standby on player off');

    # Player 2 set_volume_on_power=1 + set_room_preset_on_power=1 applied when activating Player 2
    $c2->{power} = 1;
    @HTTP_REQUESTS = ();
    @TIMERS = ();
    Plugins::MarantzDenonAVRManager::Plugin::_sendPowerSourceAndVolume(
        1, '192.168.1.93', '8080', '', 'SITV', 'MV', 46, $c2, 1
    );
    for my $tm (@TIMERS) {
        $tm->{cb}->($tm->{obj}, @{ $tm->{args} }) if ref($tm->{cb}) eq 'CODE';
    }
    ok(scalar(grep { $_ =~ /MV46/ } @HTTP_REQUESTS) >= 1, 'Player 2 set_volume_on_power=1 dispatches MV46 on switch');
    ok(scalar(grep { $_ =~ /SPPR(?:%20|\+)2/ } @HTTP_REQUESTS) >= 1, 'Player 2 set_room_preset_on_power=1 dispatches SPPR 2');

    # Player 2 pause_on_off_or_source=0 protects Player 2 from fail-safe pause on external AVR input
    $c2->{playing} = 1;
    $c2->{paused}  = 0;
    Plugins::MarantzDenonAVRManager::Plugin::_evaluateFailSafeStateForClient(
        1, 'MV', $c2, { power => 'ON', input => 'BD' }, 0
    );
    is($c2->isPlaying(), 1, 'Player 2 pause_on_off_or_source=0 skips fail-safe auto-pause');
}

# --------------------------------------------------------------------------
# 8. Version 2.6.8 parity & HTML assets checks
# --------------------------------------------------------------------------
{
    is($Plugins::MarantzDenonAVRManager::Plugin::VERSION, '2.6.8', 'Plugin.pm $VERSION is 2.6.8');

    open my $ix, '<', "$plugin_root/MarantzDenonAVRManager/install.xml" or die $!;
    local $/; my $ix_txt = <$ix>; close $ix;
    ok(($ix_txt =~ m{<version>2\.6\.8</version>}) ? 1 : 0, 'install.xml version is 2.6.8');

    open my $rx, '<', "$plugin_root/repo.xml" or die $!;
    my $rx_txt = <$rx>; close $rx;
    ok(($rx_txt =~ m{version="2\.6\.8"}) ? 1 : 0, 'repo.xml version is 2.6.8');

    open my $ch, '<:raw', "$plugin_root/MarantzDenonAVRManager/HTML/EN/plugins/MarantzDenonAVRManager/control.html" or die $!;
    my $ch_txt = <$ch>; close $ch;
    ok(($ch_txt !~ /[\x80-\xff]/) ? 1 : 0, 'control.html remains pure ASCII');
    ok(($ch_txt =~ /sec_zone_players/ && $ch_txt =~ /activate_player/) ? 1 : 0, 'control.html includes zone players switcher');

    open my $bh, '<', "$plugin_root/MarantzDenonAVRManager/HTML/EN/plugins/MarantzDenonAVRManager/settings/basic.html" or die $!;
    my $bh_txt = <$bh>; close $bh;
    ok(($bh_txt =~ /marantz-player-tabs/ && $bh_txt =~ /zone_primary_panel_/ && $bh_txt =~ /zone_extra_panel_/ && $bh_txt =~ /renderExtraPlayerPanel/) ? 1 : 0, 'basic.html includes tabbed per-player settings panel');
    ok(($bh_txt !~ /[\x80-\xff]/) ? 1 : 0, 'basic.html remains pure ASCII');
    ok(($bh_txt =~ /player_tab_add_\[% ui_prefix %\]/ && $bh_txt =~ /id="marantz_i18n"/) ? 1 : 0, 'basic.html pre-renders add-player button and uses #marantz_i18n');
    my ($bh_script) = ($bh_txt =~ m{<script[^>]*>(.*?)</script>}s);
    ok((defined $bh_script && $bh_script !~ /\[%[^%]*\|\s*string[^%]*%\]/) ? 1 : 0, 'basic.html <script> contains zero raw TT string tags');
    ok((defined $bh_script && $bh_script =~ /window\.switchMarantzTab\s*=/ && $bh_script =~ /window\.addMarantzExtraSource\s*=/) ? 1 : 0, 'basic.html <script> exposes switchMarantzTab and addMarantzExtraSource');
    ok((defined $bh_script && $bh_script =~ /function\s+_isOptionInSelect\s*\(/) ? 1 : 0, 'basic.html defines _isOptionInSelect helper used for saved extra players');
    my ($ch_script) = ($ch_txt =~ m{<script[^>]*>(.*?)</script>}s);
    ok((defined $ch_script && $ch_script !~ /\[%[^%]*\|\s*string[^%]*%\]/) ? 1 : 0, 'control.html <script> contains zero raw TT string tags');
}


# --------------------------------------------------------------------------
# 10. Source-selection playback regression tests (Telnet, HTTP, Multi-Source, Control)
# --------------------------------------------------------------------------
{
    # 10a. Single-player Telnet source switch starts stopped player (no prior awaiting_resume)
    Plugins::MarantzDenonAVRManager::Plugin::shutdownPlugin();
    %MOCK_PREFS = (
        ip                       => '192.168.1.50',
        port                     => '8080',
        mac_z1                   => '11:22:33:44:55:01',
        source_z1                => 'SISAT/CBL',
        power_on_z1              => 1,
        pause_on_off_or_source_z1 => 1,
        resume_on_source_z1      => 1,
        play_playlist_on_power_z1 => 0,
        sync_volume              => 0,
        r2_enabled               => 0,
    );
    my $s1 = Mock::Client->new(id => '11:22:33:44:55:01', name => 'Woonkamer', playing => 0, paused => 0);
    @MOCK_CLIENTS = ($s1);
    @TIMERS  = ();
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'TV' }, 'telnet');
    is($s1->isPlaying(), 0, '10a: Stopped player stays stopped on mismatched TV source');

    @TIMERS = ();
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'SAT/CBL' }, 'telnet');
    ok(scalar(@TIMERS) >= 1, '10a: Telnet source switch schedules 1.5s settle check');
    $TIMERS[-1]->{cb}->();
    is($s1->isPlaying(), 1, '10a: Telnet 1.5s settle check starts stopped player on source switch');

    # 10b. Telnet source switch bounce-back before settle timer clears pending resume
    Plugins::MarantzDenonAVRManager::Plugin::shutdownPlugin();
    $s1->{playing} = 0; $s1->{paused} = 0;
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'TV' }, 'telnet');
    @TIMERS = ();
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'SAT/CBL' }, 'telnet');
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'TV' }, 'telnet');
    $TIMERS[-1]->{cb}->() if @TIMERS;
    is($s1->isPlaying(), 0, '10b: Bouncing back to TV cancels pending source-switch resume');

    # 10c. Single-player HTTP 2-check debounce starts stopped player on source switch
    Plugins::MarantzDenonAVRManager::Plugin::shutdownPlugin();
    $s1->{playing} = 0; $s1->{paused} = 0;
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'TV' }, 'http');
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'SAT/CBL' }, 'http');
    is($s1->isPlaying(), 0, '10c: HTTP poll 1/2 waits for confirmation before starting stopped player');
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'SAT/CBL' }, 'http');
    is($s1->isPlaying(), 1, '10c: HTTP poll 2/2 retains source-switch latch and starts stopped player');

    # 10d. Manual pause while already on Lyrion source still does NOT auto-resume
    $s1->{playing} = 0; $s1->{paused} = 1;
    my $mp_req = Mock::Request->new(client => $s1, cmd => ['pause', 1], str => 'pause 1');
    Plugins::MarantzDenonAVRManager::Plugin::playbackCallback($mp_req);
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'SAT/CBL' }, 'http');
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $s1, { power => 'ON', input => 'SAT/CBL' }, 'http');
    is($s1->isPaused(), 1, '10d: Manual pause while on Lyrion source does not auto-resume');

    # 10e. Multi-source switch (Telnet): playing Player 1 (CBL/SAT) -> stopped Player 2 (TV)
    Plugins::MarantzDenonAVRManager::Plugin::shutdownPlugin();
    %MOCK_PREFS = (
        ip                        => '192.168.1.50',
        port                      => '8080',
        mac_z1                    => '11:22:33:44:55:01',
        source_z1                 => 'SISAT/CBL',
        extra_sources_z1          => '[{"mac":"11:22:33:44:55:02","source":"SITV","resume_on_source":"1","pause_on_off_or_source":"1"}]',
        power_on_z1               => 1,
        pause_on_off_or_source_z1 => 1,
        resume_on_source_z1       => 1,
        play_playlist_on_power_z1 => 0,
        sync_volume               => 0,
        r2_enabled                => 0,
    );
    my $p1 = Mock::Client->new(id => '11:22:33:44:55:01', name => 'Woonkamer', playing => 1, paused => 0);
    my $p2 = Mock::Client->new(id => '11:22:33:44:55:02', name => 'Terras', playing => 0, paused => 0);
    @MOCK_CLIENTS = ($p1, $p2);
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $p1, { power => 'ON', input => 'CBL/SAT' }, 'telnet');
    @TIMERS = ();
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $p1, { power => 'ON', input => 'TV' }, 'telnet');
    ok(scalar(@TIMERS) >= 1, '10e: Telnet multi-source switch schedules settle check');
    $TIMERS[-1]->{cb}->();
    is($p1->isPlaying(), 0, '10e: Telnet multi-source switch pauses Player 1 (CBL/SAT)');
    is($p2->isPlaying(), 1, '10e: Telnet multi-source switch starts stopped Player 2 (TV)');

    # 10f. Multi-source switch (HTTP): playing Player 1 (CBL/SAT) -> stopped Player 2 (TV)
    Plugins::MarantzDenonAVRManager::Plugin::shutdownPlugin();
    $p1->{playing} = 1; $p1->{paused} = 0;
    $p2->{playing} = 0; $p2->{paused} = 0;
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $p1, { power => 'ON', input => 'CBL/SAT' }, 'http');
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $p1, { power => 'ON', input => 'TV' }, 'http');
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $p1, { power => 'ON', input => 'TV' }, 'http');
    is($p1->isPlaying(), 0, '10f: HTTP multi-source switch pauses Player 1 (CBL/SAT)');
    is($p2->isPlaying(), 1, '10f: HTTP multi-source switch starts stopped Player 2 (TV)');

    # 10g. dispatchControlCommand('source', 'TV') does not swallow source-switch playback
    Plugins::MarantzDenonAVRManager::Plugin::shutdownPlugin();
    $p1->{playing} = 1; $p1->{paused} = 0;
    $p2->{playing} = 0; $p2->{paused} = 1;
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $p1, { power => 'ON', input => 'CBL/SAT' }, 'http');
    my $src_res = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'MV', 'source', 'TV');
    is($src_res->{ok}, 1, '10g: dispatchControlCommand source TV succeeds');
    @TIMERS = ();
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', undef, { power => 'ON', input => 'TV' }, 'telnet');
    ok(scalar(@TIMERS) >= 1, '10g: Telnet echo after control source command schedules settle check');
    $TIMERS[-1]->{cb}->();
    is($p1->isPlaying(), 0, '10g: Control source TV echo pauses Player 1');
    is($p2->isPlaying(), 1, '10g: Control source TV echo resumes Player 2');

    # 10h. dispatchControlCommand('activate_player', p2) resumes Player 2 on AVR confirmation
    Plugins::MarantzDenonAVRManager::Plugin::shutdownPlugin();
    $p1->{playing} = 1; $p1->{paused} = 0;
    $p2->{playing} = 0; $p2->{paused} = 1;
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', $p1, { power => 'ON', input => 'CBL/SAT' }, 'http');
    my $ap_res = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(1, 'MV', 'activate_player', '11:22:33:44:55:02');
    is($ap_res->{ok}, 1, '10h: dispatchControlCommand activate_player succeeds');
    is($p1->isPlaying(), 0, '10h: activate_player immediately pauses sibling Player 1');
    @TIMERS = ();
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', undef, { power => 'ON', input => 'TV' }, 'telnet');
    $TIMERS[-1]->{cb}->() if @TIMERS;
    is($p2->isPlaying(), 1, '10h: activate_player resumes Player 2 on AVR confirmation');

    # 10i. Two players sharing the same source (CBL/SAT): only active player starts
    Plugins::MarantzDenonAVRManager::Plugin::shutdownPlugin();
    $MOCK_PREFS{extra_sources_z1} = '[{"mac":"11:22:33:44:55:02","source":"SISAT/CBL","resume_on_source":"1","pause_on_off_or_source":"1"}]';
    my $sp1 = Mock::Client->new(id => '11:22:33:44:55:01', name => 'Shared 1', playing => 0, paused => 0);
    my $sp2 = Mock::Client->new(id => '11:22:33:44:55:02', name => 'Shared 2', playing => 0, paused => 0);
    @MOCK_CLIENTS = ($sp1, $sp2);
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', undef, { power => 'ON', input => 'TV' }, 'http');
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', undef, { power => 'ON', input => 'CBL/SAT' }, 'http');
    Plugins::MarantzDenonAVRManager::Plugin::_applyMarantzZoneState(1, 'MV', undef, { power => 'ON', input => 'CBL/SAT' }, 'http');
    is(($sp1->isPlaying() + $sp2->isPlaying()), 1, '10i: Only one player starts when two players share the same source');
}

print "1..$test_num\n";
exit($failures ? 1 : 0);
