package Plugins::MarantzDenonAVRManager::Control;

use strict;
use warnings;

use Slim::Utils::Prefs;
use Slim::Utils::Log;
use Slim::Utils::Strings qw(string);

our $POLL_WITHOUT_CLIENT = 0;

my $prefs = preferences('plugin.marantzdenonavrmanager');
my $log   = eval { logger('plugin.marantzdenonavrmanager') } || eval { Slim::Utils::Log->logger('plugin.marantzdenonavrmanager') };

my $registered = 0;
my $material_registered = 0;

sub _str {
    my ($key, $fallback) = @_;
    my $val = eval { string($key) };
    return ($val && $val ne $key) ? $val : ($fallback || $key);
}

sub register {
    return if $registered;
    $registered = 1;

    # 1. Web UI Control Page & AJAX API (Classic Web UI, Material Skin iframe, browser/mobile)
    eval {
        require Slim::Web::Pages;
        for my $prefix ('plugins/MarantzDenonAVRManager', 'settings/plugins/MarantzDenonAVRManager') {
            Slim::Web::Pages->addPageFunction("$prefix/control.html", \&controlPage);
            Slim::Web::Pages->addPageFunction("$prefix/control.json", \&controlAjax);
        }
        Slim::Web::Pages->addPageLinks('plugins', {
            'PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_MENU' => 'plugins/MarantzDenonAVRManager/control.html',
        });
        Slim::Web::Pages->addPageLinks('icons', {
            'PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_MENU' => 'plugins/MarantzDenonAVRManager/html/images/avr_control_svg.png',
        });
    };

    # 2. LMS CLI & JSON-RPC Dispatch Commands
    eval {
        require Slim::Control::Request;
        Slim::Control::Request::addDispatch(
            ['marantzdenonavrmanager', 'status'],
            [0, 1, 1, \&cliStatus]
        );
        Slim::Control::Request::addDispatch(
            ['marantzdenonavrmanager', 'cmd', '_action', '_value'],
            [0, 0, 1, \&cliCmd]
        );
        Slim::Control::Request::addDispatch(
            ['marantzdenonavrmanager', 'menu', '_index', '_quantity'],
            [0, 1, 1, \&jiveMenu]
        );
    };

    # 3. Native Jive / SqueezePlay / Material Skin / Hardware Extras Menu
    eval {
        require Slim::Control::Jive;
        if (Slim::Control::Jive->can('registerPluginMenu')) {
            Slim::Control::Jive::registerPluginMenu([{
                text    => _str('PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_MENU', 'Marantz & Denon AVR Control'),
                id      => 'marantzdenonavrmanagerControlMenu',
                node    => 'extras',
                weight  => 85,
                actions => {
                    go => {
                        cmd    => ['marantzdenonavrmanager', 'menu'],
                        params => { menu => 1 },
                    },
                },
            }], 'extras');
        }
    };

    # 4. Material Skin Custom Actions (only if MaterialSkin is already loaded;
    #    otherwise Plugin::postinitPlugin invokes registerMaterialActions once all plugins load)
    registerMaterialActions();
}

sub _formatColonMac {
    my $raw = lc(defined $_[0] ? $_[0] : '');
    $raw =~ s/[^a-f0-9]//g;
    return '' unless length($raw) == 12;
    return join(':', ($raw =~ /../g));
}

sub _materialTitleFields {
    my $active = _str('PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_MENU', 'Marantz & Denon AVR Control');
    return (
        title      => $active,
        'title-en' => 'Marantz & Denon AVR Control',
        'title-nl' => 'Marantz & Denon AVR Bediening',
        'title-de' => 'Marantz & Denon AVR Steuerung',
        'title-fr' => 'Contrôle Ampli Marantz & Denon',
        'title-es' => 'Control de Receptor Marantz & Denon',
        'title-it' => 'Controllo Sintoamplificatore Marantz & Denon',
    );
}

sub registerMaterialActions {
    return if $material_registered;
    my $loaded = $INC{'Plugins/MaterialSkin/Plugin.pm'} || eval { Plugins::MaterialSkin::Plugin->can('registerCustomAction') };
    return unless $loaded && eval { Plugins::MaterialSkin::Plugin->can('registerCustomAction') };
    $material_registered = 1;

    my %titles  = _materialTitleFields();
    my $svg_rel = 'plugins/MarantzDenonAVRManager/html/images/avr_control.svg';

    # Top-level AVR Control entry in Material Skin's Players drawer section:
    # Registered without a 'players' filter so it stays visible regardless of which
    # player is currently selected, and omits the duplicate 'settings' entry below.
    # Opening control.html without ?player= suppresses Material's player selector.
    eval {
        Plugins::MaterialSkin::Plugin::registerCustomAction('players', {
            %titles,
            iframe  => 'plugins/MarantzDenonAVRManager/control.html',
            svg     => $svg_rel,
            toolbar => { %titles },
        });
    };

    # Also expose a direct per-player action in Material's Manage Players menu
    # for every player (primary + extra sources) bound to an AVR zone.
    my %seen_macs;
    my @receivers = $prefs->get('r2_enabled') ? (1, 2) : (1);
    for my $rec (@receivers) {
        for my $zone ('MV', 'Z2') {
            my $zone_bindings = eval { Plugins::MarantzDenonAVRManager::Plugin::getZoneBindings($rec, $zone) } || [];
            for my $zb (@$zone_bindings) {
                my $mac = _formatColonMac($zb->{mac});
                next unless $mac && !$seen_macs{$mac}++;

                my $zone_url = "plugins/MarantzDenonAVRManager/control.html?rec=$rec&zone=$zone";
                eval {
                    Plugins::MaterialSkin::Plugin::registerCustomAction($mac, {
                        %titles,
                        iframe  => $zone_url,
                        svg     => $svg_rel,
                        toolbar => { %titles },
                    });
                };
            }
        }
    }
}

sub refreshMaterialActions {
    $material_registered = 0;
    registerMaterialActions();
}

sub _resolveTargetRecZone {
    my ($client, $rec_param, $zone_param) = @_;

    my ($rec, $zone);
    if (defined $rec_param && $rec_param ne '') {
        $rec = ($rec_param =~ /^\s*2\s*$/ && $prefs->get('r2_enabled')) ? 2 : 1;
    }
    if ($zone_param) {
        $zone = (uc($zone_param) eq 'Z2') ? 'Z2' : 'MV';
    }

    if ((!$rec || !$zone) && $client) {
        my ($b_rec, $b_zone) = Plugins::MarantzDenonAVRManager::Plugin::getClientBinding($client);
        $rec  ||= $b_rec;
        $zone ||= $b_zone;
    }

    $rec  ||= 1;
    $zone ||= 'MV';
    return ($rec, $zone);
}

sub getSourcesForZone {
    my ($rec, $zone) = @_;
    require Plugins::MarantzDenonAVRManager::Settings unless Plugins::MarantzDenonAVRManager::Settings->can("getDefaultSourcesZ1");
    my $raw_list = ($zone eq 'Z2')
        ? Plugins::MarantzDenonAVRManager::Settings::getDefaultSourcesZ2()
        : Plugins::MarantzDenonAVRManager::Settings::getDefaultSourcesZ1();

    my @out;
    for my $item (@$raw_list) {
        next if Plugins::MarantzDenonAVRManager::Plugin::isSourceHiddenForReceiver($rec, $item->{value});
        my $custom = Plugins::MarantzDenonAVRManager::Plugin::getCustomInputLabel($rec, $item->{value}, '');
        push @out, {
            value => $item->{value},
            name  => $custom ? "$custom ($item->{name})" : $item->{name},
            short => $custom || $item->{name},
        };
    }
    return \@out;
}

sub getQuickSelectsForZone {
    my ($rec, $zone) = @_;
    require Plugins::MarantzDenonAVRManager::Settings unless Plugins::MarantzDenonAVRManager::Settings->can("getDefaultSourcesZ1");
    my $brand = Plugins::MarantzDenonAVRManager::Plugin::getEffectiveReceiverBrand($rec);
    return Plugins::MarantzDenonAVRManager::Settings::getFilteredQuickSelects($zone, $brand);
}

sub getSoundModes {
    require Plugins::MarantzDenonAVRManager::Settings unless Plugins::MarantzDenonAVRManager::Settings->can("getDefaultSourcesZ1");
    return Plugins::MarantzDenonAVRManager::Settings::getDefaultSoundModesZ1();
}

sub getRoomPresets {
    my ($rec) = @_;
    require Plugins::MarantzDenonAVRManager::Settings unless Plugins::MarantzDenonAVRManager::Settings->can("getDefaultSourcesZ1");
    my $room_eq = Plugins::MarantzDenonAVRManager::Plugin::getEffectiveRoomEq($rec || 1);
    return Plugins::MarantzDenonAVRManager::Settings::getFilteredRoomPresets($room_eq);
}

sub _buildPayload {
    my ($rec, $zone, $extra) = @_;
    my $snap = Plugins::MarantzDenonAVRManager::Plugin::getControlSnapshot($rec, $zone);
    my $all  = Plugins::MarantzDenonAVRManager::Plugin::getAllControlSnapshots();

    return {
        ok            => 1,
        receiver      => $rec,
        zone          => $zone,
        r2_enabled    => $prefs->get('r2_enabled') ? 1 : 0,
        snapshot      => $snap,
        snapshots     => $all,
        sources       => getSourcesForZone($rec, $zone),
        quick_selects => getQuickSelectsForZone($rec, $zone),
        sound_modes   => ($zone eq 'MV') ? getSoundModes() : [],
        room_presets  => ($zone eq 'MV') ? getRoomPresets($rec) : [],
        %{ $extra || {} },
    };
}

sub _sendJson {
    my ($client, $params, $callback, $httpClient, $response, $data) = @_;
    require Plugins::MarantzDenonAVRManager::Settings unless Plugins::MarantzDenonAVRManager::Settings->can("getDefaultSourcesZ1");
    return Plugins::MarantzDenonAVRManager::Settings::_sendJsonResponse(
        __PACKAGE__, $params, $callback, $httpClient, $response, $data, '{"ok":0}'
    );
}

sub controlPage {
    my ($client, $params, $callback, $httpClient, $response) = @_;

    my ($rec, $zone) = _resolveTargetRecZone(
        $client,
        $params ? $params->{rec}  : undef,
        $params ? $params->{zone} : undef
    );

    local $POLL_WITHOUT_CLIENT = 1;
    Plugins::MarantzDenonAVRManager::Plugin::refreshZoneStatus($rec, $zone);

    my $payload = _buildPayload($rec, $zone);
    $params ||= {};
    for my $k (keys %$payload) {
        $params->{$k} = $payload->{$k};
    }
    $params->{active_rec}  = $rec;
    $params->{active_zone} = $zone;
    $params->{csrfToken}   = eval { Slim::Web::HTTP::CSRF->token() } || $params->{csrfToken} || '';

    return Slim::Web::HTTP::filltemplatefile('plugins/MarantzDenonAVRManager/control.html', $params);
}

sub controlAjax {
    my ($client, $params, $callback, $httpClient, $response) = @_;
    $params ||= {};

    my ($rec, $zone) = _resolveTargetRecZone($client, $params->{rec}, $params->{zone});

    if (defined $params->{action} && $params->{action} ne '') {
        my ($csrf_ok, $csrf_err) = Plugins::MarantzDenonAVRManager::Settings::_verifyAjaxCsrf($params, $httpClient);
        unless ($csrf_ok) {
            my $resp_obj = $response;
            if (!defined $resp_obj && defined $httpClient && eval { $httpClient->can('code') }) {
                $resp_obj = $httpClient;
            }
            eval { $resp_obj->code(403); } if defined $resp_obj && ref($resp_obj) && eval { $resp_obj->can('code') };
            return _sendJson($client, $params, $callback, $httpClient, $response, {
                ok    => 0,
                error => $csrf_err || 'Forbidden',
            });
        }
        my $res = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand(
            $rec, $zone, $params->{action}, $params->{value}
        );
        my $payload = _buildPayload($rec, $zone, {
            ok        => $res->{ok} ? 1 : 0,
            error     => $res->{error},
            action    => $res->{action},
            command   => $res->{command},
            transport => $res->{transport},
        });
        return _sendJson($client, $params, $callback, $httpClient, $response, $payload);
    }

    if ($params->{refresh}) {
        local $POLL_WITHOUT_CLIENT = 1;
        Plugins::MarantzDenonAVRManager::Plugin::refreshZoneStatus($rec, $zone);
    }
    if ($params->{refresh_channels} && $zone eq 'MV') {
        Plugins::MarantzDenonAVRManager::Plugin::refreshChannelLevels($rec, 1);
    }

    return _sendJson($client, $params, $callback, $httpClient, $response, _buildPayload($rec, $zone));
}

# --------------------------------------------------------------------------
# LMS CLI / JSON-RPC Handlers: marantzdenonavrmanager status | marantzdenonavrmanager cmd
# --------------------------------------------------------------------------
sub cliStatus {
    my $request = shift;
    return unless $request;

    my ($rec, $zone) = _resolveTargetRecZone(
        $request->client(),
        $request->getParam('rec'),
        $request->getParam('zone')
    );

    if ($request->getParam('refresh')) {
        local $POLL_WITHOUT_CLIENT = 1;
        Plugins::MarantzDenonAVRManager::Plugin::refreshZoneStatus($rec, $zone);
    }

    my $snap = Plugins::MarantzDenonAVRManager::Plugin::getControlSnapshot($rec, $zone);
    for my $k (qw(receiver zone zone_label enabled ip port telnet_status power source configured_source surround volume volume_db max_volume mute client_id client_name idle_remaining)) {
        $request->addResult($k, $snap->{$k}) if defined $snap->{$k};
    }

    my $all = Plugins::MarantzDenonAVRManager::Plugin::getAllControlSnapshots();
    $request->addResult('count', scalar(@$all));
    my $idx = 0;
    for my $s (@$all) {
        $request->addResultLoop('receivers_loop', $idx, $_, $s->{$_})
            for grep { defined $s->{$_} } qw(receiver zone zone_label enabled ip port telnet_status power source surround volume volume_db max_volume mute client_name);
        $idx++;
    }

    $request->setStatusDone();
}

sub cliCmd {
    my $request = shift;
    return unless $request;

    my $action = $request->getParam('_action') || $request->getParam('action') || '';
    my $value  = $request->getParam('_value');
    $value     = $request->getParam('value') unless defined $value;

    my ($rec, $zone) = _resolveTargetRecZone(
        $request->client(),
        $request->getParam('rec'),
        $request->getParam('zone')
    );

    my $res = Plugins::MarantzDenonAVRManager::Plugin::dispatchControlCommand($rec, $zone, $action, $value);
    $request->addResult('ok',        $res->{ok} ? 1 : 0);
    $request->addResult('receiver',  $rec);
    $request->addResult('zone',      $zone);
    $request->addResult('command',   $res->{command})   if defined $res->{command};
    $request->addResult('transport', $res->{transport}) if defined $res->{transport};
    $request->addResult('error',     $res->{error})     if defined $res->{error};

    if ($res->{snapshot}) {
        for my $k (qw(power source surround volume volume_db mute)) {
            $request->addResult($k, $res->{snapshot}{$k}) if defined $res->{snapshot}{$k};
        }
    }

    $request->setStatusDone();
}

# --------------------------------------------------------------------------
# Native Jive / SqueezePlay / Material Skin Menu: marantzdenonavrmanager menu
# --------------------------------------------------------------------------
sub jiveMenu {
    my $request = shift;
    return unless $request;

    my ($rec, $zone) = _resolveTargetRecZone(
        $request->client(),
        $request->getParam('rec'),
        $request->getParam('zone')
    );
    my $level = lc($request->getParam('level') || 'root');
    my $snap  = Plugins::MarantzDenonAVRManager::Plugin::getControlSnapshot($rec, $zone);

    my @items;
    my $addAction = sub {
        my ($text, $action, $value) = @_;
        push @items, {
            text       => $text,
            style      => 'itemNoArrow',
            nextWindow => 'refresh',
            onClick    => 'refreshMe',
            actions    => {
                do => {
                    player => 0,
                    cmd    => ['marantzdenonavrmanager', 'cmd', $action, $value],
                    params => { rec => $rec, zone => $zone },
                },
            },
        };
    };

    my $addSub = sub {
        my ($text, $sub_level, $extra_params) = @_;
        push @items, {
            text    => $text,
            actions => {
                go => {
                    player => 0,
                    cmd    => ['marantzdenonavrmanager', 'menu'],
                    params => {
                        menu  => 1,
                        rec   => $rec,
                        zone  => $zone,
                        level => $sub_level,
                        %{ $extra_params || {} },
                    },
                },
            },
        };
    };

    if ($level eq 'players') {
        for my $zp (@{ $snap->{zone_players} || [] }) {
            my $mark = $zp->{is_active} ? '* ' : '';
            my $src  = $zp->{source_label} || $zp->{source} || '';
            my $lbl  = $src ? "$mark$zp->{name} ($src)" : "$mark$zp->{name}";
            $addAction->($lbl, 'activate_player', $zp->{mac});
        }
    } elsif ($level eq 'sources') {
        for my $src (@{ getSourcesForZone($rec, $zone) }) {
            my $mark = (Plugins::MarantzDenonAVRManager::Plugin::_isSourceMatch($src->{value}, $snap->{source})) ? '* ' : '';
            $addAction->("$mark$src->{short}", 'source', $src->{value});
        }
    } elsif ($level eq 'quickselects') {
        for my $qs (@{ getQuickSelectsForZone($rec, $zone) }) {
            $addAction->($qs->{name}, 'quickselect', $qs->{value});
        }
    } elsif ($level eq 'soundmodes' && $zone eq 'MV') {
        for my $sm (@{ getSoundModes() }) {
            my $clean_sm = uc($sm->{value});
            $clean_sm =~ s/^MS//;
            my $mark = ($snap->{surround} && uc($snap->{surround}) eq $clean_sm) ? '* ' : '';
            $addAction->("$mark$sm->{name}", 'soundmode', $sm->{value});
        }
    } elsif ($level eq 'roompresets' && $zone eq 'MV') {
        my $room_eq = Plugins::MarantzDenonAVRManager::Plugin::getEffectiveRoomEq($rec);
        for my $rp (@{ getRoomPresets($rec) }) {
            $addAction->($rp->{name}, 'roompreset', $rp->{value});
        }
        if ($room_eq eq 'audyssey' || $room_eq eq 'both') {
            $addAction->('Dynamic Volume: Off',    'roompreset', 'PSDYNVOL OFF');
            $addAction->('Dynamic Volume: Light',  'roompreset', 'PSDYNVOL LIT');
            $addAction->('Dynamic Volume: Medium', 'roompreset', 'PSDYNVOL MED');
            $addAction->('Dynamic Volume: Heavy',  'roompreset', 'PSDYNVOL HEV');
        }
    } elsif ($level eq 'volume') {
        $addAction->('Volume +5', 'volume', '+5');
        $addAction->('Volume +2', 'volume', '+2');
        $addAction->('Volume -2', 'volume', '-2');
        $addAction->('Volume -5', 'volume', '-5');
        for my $preset (20, 30, 40, 50, 60) {
            my $max_v = defined($snap->{max_volume}) ? $snap->{max_volume} : 98;
            next if $preset > $max_v;
            $addAction->("Volume $preset (" . Plugins::MarantzDenonAVRManager::Plugin::_formatZoneVolumeDb($preset) . ")", 'volume', "$preset");
        }
        $addAction->($snap->{mute} ? 'Unmute' : 'Mute', 'mute', 'toggle');
    } elsif ($level eq 'channels' && $zone eq 'MV') {
        Plugins::MarantzDenonAVRManager::Plugin::refreshChannelLevels($rec, 0);
        my $mode_lbl = _str('PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_MODE', 'Mode');
        my $mode_val = $snap->{surround} || 'Auto';
        push @items, {
            text  => "$mode_lbl: $mode_val",
            style => 'itemNoArrow',
        };
        for my $ch (@{ $snap->{channels} || [] }) {
            $addSub->("$ch->{label}: [$ch->{db_label}]", 'channel_edit', { ch => $ch->{code} });
        }
        $addAction->(_str('PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_RESET_CHANNELS', 'Reset All Channels (0 dB)'), 'channellevel', 'reset');
    } elsif ($level eq 'channel_edit' && $zone eq 'MV') {
        my $ch_code = uc($request->getParam('ch') || 'FL');
        my ($cur_ch) = grep { $_->{code} eq $ch_code } @{ $snap->{channels} || [] };
        my $ch_lbl = $cur_ch ? $cur_ch->{label} : $ch_code;
        my $db_lbl = $cur_ch ? $cur_ch->{db_label} : '0 dB';
        push @items, {
            text  => "$ch_lbl: [$db_lbl]",
            style => 'itemNoArrow',
        };
        $addAction->('+1 dB',   'channellevel', "$ch_code:step:+1");
        $addAction->('+0.5 dB', 'channellevel', "$ch_code:step:+0.5");
        $addAction->('-0.5 dB', 'channellevel', "$ch_code:step:-0.5");
        $addAction->('-1 dB',   'channellevel', "$ch_code:step:-1");
        $addAction->(_str('PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_RESET_ONE', 'Reset to 0 dB'), 'channellevel', "$ch_code:0");
    } elsif ($level eq 'sleep') {
        $addAction->('Sleep Timer: Off', 'sleep', 'off');
        for my $m (15, 30, 45, 60, 90, 120) {
            $addAction->("Sleep Timer: $m min", 'sleep', "$m");
        }
        if ($zone eq 'MV') {
            $addAction->('Dimmer: Bright', 'dimmer', 'BRI');
            $addAction->('Dimmer: Dim',    'dimmer', 'DIM');
            $addAction->('Dimmer: Dark',   'dimmer', 'DAR');
            $addAction->('Dimmer: Off',    'dimmer', 'OFF');
            $addAction->('Eco Mode: Auto', 'eco',    'AUTO');
            $addAction->('Eco Mode: On',   'eco',    'ON');
            $addAction->('Eco Mode: Off',  'eco',    'OFF');
        }
    } elsif ($level eq 'zones') {
        for my $s (@{ Plugins::MarantzDenonAVRManager::Plugin::getAllControlSnapshots() }) {
            my $lbl = "Receiver $s->{receiver} - $s->{zone_label} [$s->{power}]";
            $addSub->($lbl, 'root', { rec => $s->{receiver}, zone => $s->{zone} });
        }
    } else {
        my $pwr_lbl  = ($snap->{power} eq 'ON') ? 'Power: ON (Turn Off)' : 'Power: STANDBY (Turn On)';
        my $vol_lbl  = defined($snap->{volume}) ? "$snap->{volume} ($snap->{volume_db})" : '--';
        my $mute_lbl = $snap->{mute} ? ' [Muted]' : '';
        my $src_lbl  = $snap->{source} ? Plugins::MarantzDenonAVRManager::Plugin::getCustomInputLabel($rec, $snap->{source}, $snap->{source}) : '--';

        $addAction->($pwr_lbl, 'power', 'toggle');
        $addAction->('All Zones Standby (PWSTANDBY)', 'power', 'standby_all') if $zone eq 'MV';
        $addSub->("Volume: $vol_lbl$mute_lbl", 'volume');
        $addAction->($snap->{mute} ? 'Mute: ON (Unmute)' : 'Mute: OFF (Mute)', 'mute', 'toggle');
        $addSub->("Input Source ($src_lbl)", 'sources');
        $addSub->('Smart / Quick Select', 'quickselects');
        if ($zone eq 'MV') {
            $addSub->('Sound Mode (' . ($snap->{surround} || 'Auto') . ')', 'soundmodes');
            $addSub->(_str('PLUGIN_MARANTZDENONAVRMANAGER_CONTROL_CHANNELS', 'Channel Level Adjustment'), 'channels');
            my $req_mode = Plugins::MarantzDenonAVRManager::Plugin::getEffectiveRoomEq($rec);
            if ($req_mode ne 'none') {
                my $rp_lbl = ($req_mode eq 'dirac')
                    ? 'Dirac Live'
                    : ($req_mode eq 'audyssey' ? 'Audyssey / Night Mode' : 'Dirac / Audyssey / Night Mode');
                $addSub->($rp_lbl, 'roompresets');
            }
        }
        if ($snap->{zone_players} && scalar(@{ $snap->{zone_players} }) > 1) {
            my $ap = $snap->{client_name} || '-';
            $addSub->("Active Zone Player ($ap)", 'players');
        }
        $addSub->('Sleep Timer / Dimmer / Eco', 'sleep');
        $addSub->("Switch Receiver / Zone (R$rec $zone)", 'zones');
    }

    my $total   = scalar(@items);
    my $raw_idx = $request->getParam('_index');
    my $index   = (defined $raw_idx && $raw_idx =~ /^\d+$/) ? int($raw_idx) : 0;
    $index      = $total if $index > $total;
    my $raw_qty = $request->getParam('_quantity');
    my $qty     = (defined $raw_qty && $raw_qty =~ /^\d+$/) ? int($raw_qty) : ($total || 50);
    my $end     = $index + $qty - 1;
    $end = $total - 1 if $end >= $total;

    $request->addResult('count', $total);
    $request->addResult('offset', $index);
    my $out_idx = 0;
    for my $i ($index .. $end) {
        next unless $items[$i];
        if ($request->can('setResultLoopHash')) {
            $request->setResultLoopHash('item_loop', $out_idx, $items[$i]);
        } else {
            for my $k (keys %{ $items[$i] }) {
                $request->addResultLoop('item_loop', $out_idx, $k, $items[$i]{$k});
            }
        }
        $out_idx++;
    }

    $request->setStatusDone();
}

1;
