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

our %DISK_PREFS;

BEGIN {
    # Mimics real LMS Slim::Utils::Prefs::Namespace behavior across restarts:
    # - set($k, undef) removes/nulls the key in YAML
    # - init(\%defaults) restores default whenever !defined $store{$k}
    $INC{'Slim/Utils/Prefs.pm'} = __FILE__;
    package Slim::Utils::Prefs;
    use Exporter 'import';
    our @EXPORT = qw(preferences);
    sub preferences {
        my $ns = shift || '';
        return bless { ns => $ns }, 'Mock::LmsPrefs';
    }
    package Mock::LmsPrefs;
    sub init {
        my ($self, $defs) = @_;
        return unless ($self->{ns} || '') eq 'plugin.marantzdenonavrmanager';
        for my $k (keys %$defs) {
            if (!defined $main::DISK_PREFS{$k}) {
                $main::DISK_PREFS{$k} = $defs->{$k};
            }
        }
    }
    sub get {
        my ($self, $k) = @_;
        return ($self->{ns} || '') eq 'plugin.marantzdenonavrmanager' ? $main::DISK_PREFS{$k} : undef;
    }
    sub set {
        my ($self, $k, $v) = @_;
        return unless ($self->{ns} || '') eq 'plugin.marantzdenonavrmanager';
        if (!defined $v) {
            delete $main::DISK_PREFS{$k};
        } else {
            $main::DISK_PREFS{$k} = $v;
        }
    }
    sub setChange {}

    # Mimics real LMS Slim::Web::Settings::handler:
    # - When saveSettings is set, writes defined pref_$k values via $prefs->set
    # - (If pref_$k is undef, either deletes or skips it)
    $INC{'Slim/Web/Settings.pm'} = __FILE__;
    package Slim::Web::Settings;
    sub new { bless {}, shift }
    sub name {}
    sub page {}
    sub handler {
        my ($class, $client, $params, $callback, @args) = @_;
        if ($params && $params->{'saveSettings'}) {
            my ($prefs_obj, @names) = $class->prefs($client, $params);
            for my $k (@names) {
                if (defined $params->{"pref_$k"}) {
                    $prefs_obj->set($k, $params->{"pref_$k"});
                } else {
                    $prefs_obj->set($k, undef);
                }
            }
        }
        return '';
    }

    $INC{'Slim/Utils/Log.pm'} = __FILE__;
    package Slim::Utils::Log;
    use Exporter 'import';
    our @EXPORT = qw(logger);
    sub logger { return bless {}, 'Mock::PersistLog'; }
    sub addLogCategory { return bless {}, 'Mock::PersistLog'; }
    package Mock::PersistLog;
    sub is_debug { 0 }
    sub is_info  { 0 }
    sub debug {}
    sub info  {}
    sub warn  {}
    sub error {}

    $INC{'Slim/Plugin/Base.pm'} = __FILE__;
    package Slim::Plugin::Base;
    sub initPlugin {}

    $INC{'Slim/Control/Request.pm'} = __FILE__;
    package Slim::Control::Request;
    sub subscribe {}
    sub unsubscribe {}
    sub addDispatch {}

    $INC{'Slim/Utils/Timers.pm'} = __FILE__;
    package Slim::Utils::Timers;
    sub setTimer {}
    sub killTimers {}

    $INC{'Slim/Player/Client.pm'} = __FILE__;
    package Slim::Player::Client;
    sub clients { () }

    $INC{'Slim/Utils/Strings.pm'} = __FILE__;
    package Slim::Utils::Strings;
    use Exporter 'import';
    our @EXPORT_OK = qw(string);
    sub string { return shift; }
}

package main;

require "$plugin_root/MarantzDenonAVRManager/Plugin.pm";
$INC{'Plugins/MarantzDenonAVRManager/Plugin.pm'} = "$plugin_root/MarantzDenonAVRManager/Plugin.pm";
require "$plugin_root/MarantzDenonAVRManager/Settings.pm";
$INC{'Plugins/MarantzDenonAVRManager/Settings.pm'} = "$plugin_root/MarantzDenonAVRManager/Settings.pm";

my $prefs_obj   = Slim::Utils::Prefs::preferences('plugin.marantzdenonavrmanager');
my $init_defs   = Plugins::MarantzDenonAVRManager::Plugin::_buildInitDefaults();
my @all_prefs   = Plugins::MarantzDenonAVRManager::Settings::_buildPrefNames();
my @bool_prefs  = grep { Plugins::MarantzDenonAVRManager::Settings::_isBoolPrefKey($_) } @all_prefs;

is(scalar(@bool_prefs), 47, 'All 47 boolean preferences are enumerated');

# 1. Fresh install defaults still initialize cleanly
%DISK_PREFS = ();
$prefs_obj->init($init_defs);
for my $k (qw(sync_volume force_volume_control power_on_z1 set_volume_on_power_z1 pause_on_off_or_source_z1 resume_on_source_z1 r2_sync_volume r2_force_volume_control r2_power_on_z1 r2_set_volume_on_power_z1 r2_pause_on_off_or_source_z1 r2_resume_on_source_z1)) {
    is($DISK_PREFS{$k}, 1, "Fresh install default for $k is 1");
}
is($DISK_PREFS{play_only_if_empty_z1}, 0, 'Fresh install default for play_only_if_empty_z1 is 0');

# 2. Simulate user previously having ALL 47 boolean settings enabled ('1'),
#    then unchecking ALL checkboxes and setting shuffle to '0' and zeroable numeric prefs to '0',
#    saving via Settings->handler, and restarting LMS ($prefs->init).
for my $k (@bool_prefs) {
    $DISK_PREFS{$k} = '1';
}

my $uncheck_params = {
    saveSettings               => 1,
    pref_ip                    => '192.168.1.93',
    pref_port                  => '8080',
    pref_standby_poll_interval => '0',
    pref_startup_delay_z1      => '0',
    pref_startup_delay_z2      => '0',
    pref_power_volume_z1       => '0',
    pref_power_volume_z2       => '0',
    pref_max_volume_z1         => '0',
    pref_max_volume_z2         => '0',
    pref_idle_timeout_z1       => '0',
    pref_idle_timeout_z2       => '0',
    pref_r2_standby_poll_interval => '0',
    pref_r2_startup_delay_z1   => '0',
    pref_r2_startup_delay_z2   => '0',
    pref_r2_power_volume_z1    => '0',
    pref_r2_power_volume_z2    => '0',
    pref_r2_max_volume_z1      => '0',
    pref_r2_max_volume_z2      => '0',
    pref_r2_idle_timeout_z1    => '0',
    pref_r2_idle_timeout_z2    => '0',
    pref_shuffle_z1            => '0',
    pref_shuffle_z2            => '0',
    pref_r2_shuffle_z1         => '0',
    pref_r2_shuffle_z2         => '0',
    # All 43 checkboxes deliberately omitted (HTML browser behavior for unchecked checkboxes!)
};

Plugins::MarantzDenonAVRManager::Settings->handler(undef, $uncheck_params, sub {});

# Simulate LMS restart: YAML reloads persisted defined keys and Plugin.pm runs init(_buildInitDefaults())
$prefs_obj->init($init_defs);

for my $k (@bool_prefs) {
    is($DISK_PREFS{$k}, '0', "Boolean pref $k stays '0' after save + simulated LMS restart");
}

for my $k (qw(
    standby_poll_interval startup_delay_z1 startup_delay_z2 power_volume_z1 power_volume_z2
    max_volume_z1 max_volume_z2 idle_timeout_z1 idle_timeout_z2
    r2_standby_poll_interval r2_startup_delay_z1 r2_startup_delay_z2 r2_power_volume_z1 r2_power_volume_z2
    r2_max_volume_z1 r2_max_volume_z2 r2_idle_timeout_z1 r2_idle_timeout_z2
)) {
    is($DISK_PREFS{$k}, '0', "Numeric zero pref $k stays '0' after save + simulated LMS restart");
}

# 3. Verify checking all 47 boolean prefs persists '1' across LMS restart
my $check_params = { saveSettings => 1 };
for my $k (@bool_prefs) {
    $check_params->{"pref_$k"} = '1';
}
Plugins::MarantzDenonAVRManager::Settings->handler(undef, $check_params, sub {});
$prefs_obj->init($init_defs);
for my $k (@bool_prefs) {
    is($DISK_PREFS{$k}, '1', "Checked boolean pref $k stays '1' after save + simulated LMS restart");
}

# 4. Verify edge normalization values (arrayref, false, off, empty, partial _sanitizeSubmittedParams)
my $edge_params = {
    saveSettings             => 1,
    pref_sync_volume         => ['0', '1'],
    pref_power_on_z1         => 'false',
    pref_pause_on_off_or_source_z1 => 'off',
    pref_resume_on_source_z1 => '',
    pref_play_only_if_empty_z1 => 'true',
    pref_playlist_type_z1    => 'DYNAMIC',
};
Plugins::MarantzDenonAVRManager::Settings->handler(undef, $edge_params, sub {});
$prefs_obj->init($init_defs);
is($DISK_PREFS{sync_volume},               '1',       'Arrayref ["0","1"] normalizes to 1');
is($DISK_PREFS{power_on_z1},               '0',       'String "false" normalizes to 0');
is($DISK_PREFS{pause_on_off_or_source_z1}, '0',       'String "off" normalizes to 0');
is($DISK_PREFS{resume_on_source_z1},       '0',       'Empty string normalizes to 0');
is($DISK_PREFS{play_only_if_empty_z1},     '1',       'String "true" normalizes to 1');
is($DISK_PREFS{playlist_type_z1},          'dynamic', 'playlist_type normalizes to lowercase dynamic');

my $partial = { pref_ip => '10.0.0.5', pref_sync_volume => '0' };
Plugins::MarantzDenonAVRManager::Settings::_sanitizeSubmittedParams($partial);
ok(!exists $partial->{pref_power_on_z1}, '_sanitizeSubmittedParams does not inject missing keys into partial hashes');
is($partial->{pref_sync_volume}, '0', '_sanitizeSubmittedParams preserves and normalizes present bool keys');

print "1..$test_num\n";
exit($failures ? 1 : 0);
