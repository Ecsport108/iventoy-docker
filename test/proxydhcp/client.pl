#!/usr/bin/perl
# Test client for wimguardium-proxydhcp: plays a PXE firmware's proxy-DHCP exchange.
# Usage: client.pl MAC ARCH [IP] [MODE]
#   -> prints "offer ack FILE", "offer no-ack" or "no offer". When FILE is WDS's network boot
#   program (wdsmgfw*.efi) it plays that program too: a second request with option 250, whose
#   answer must carry options 250 and 252 -> "offer ack FILE handoff FILE2".
# IP: the device's address (default 10.99.0.2). MODE adds the TFTP downloads a device makes
# (from the address in the answer; a size probe first, as firmware does):
#   refuse   the first file, then nothing (as if Secure Boot refused it)
#   stall    with a WDS start: also the handoff and the boot manager, then nothing
#   install  also \boot\bcd and \sources\boot.wim (blocks of 1456 bytes, 16 per ack, as the
#            boot manager does when started through WDS); prints " winpe MD5" at the end
use strict;
use warnings;
use Socket qw(:DEFAULT inet_aton inet_ntoa);

my ($mac, $arch, $ip, $mode) = @ARGV;
$ip //= '10.99.0.2'; $mode //= '';
my $me = inet_aton($ip);
my $chaddr = pack('H12', join '', split /:/, $mac) . ("\0" x 10);
my $xid = pack('N', int rand 0xffffffff);
my $magic = pack('C4', 99, 130, 83, 99);
my $guid = "\0" . ("\x11" x 16);
my $vc = sprintf 'PXEClient:Arch:%05d:UNDI:003001', $arch;
sub pkt {
    my ($type, $ciaddr, $extra) = @_;
    return pack('CCCC', 1, 1, 6, 0) . $xid . pack('nn', 0, 0x8000) . $ciaddr . ("\0" x 12)
         . $chaddr . ("\0" x 192) . $magic
         . pack('CCC', 53, 1, $type) . pack('CCn', 93, 2, $arch)
         . pack('CC', 97, 17) . $guid . pack('CC', 60, length $vc) . $vc . ($extra // '') . chr(255);
}
sub options {
    my $p = shift; my %o; my $i = 240;
    while ($i < length $p) {
        my $c = ord substr($p, $i, 1); last if $c == 255;
        if ($c == 0) { $i++; next }
        my $l = ord substr($p, $i + 1, 1); $o{$c} = substr($p, $i + 2, $l); $i += 2 + $l;
    }
    return \%o;
}
sub wait_reply {
    my ($s, $want_type) = @_;
    my $end = time + 3;
    while (time < $end) {
        my $rin = ''; vec($rin, fileno($s), 1) = 1;
        next unless select(my $r = $rin, undef, undef, 0.5);
        recv($s, my $p, 1500, 0);
        next unless length($p) > 240 && substr($p, 4, 4) eq $xid;
        my $o = options($p);
        next unless defined $o->{53} && ord($o->{53}) == $want_type;
        return ($p, $o);
    }
    return;
}

socket(my $b, PF_INET, SOCK_DGRAM, 17) or die $!;
setsockopt($b, SOL_SOCKET, SO_BROADCAST, 1);
setsockopt($b, SOL_SOCKET, SO_REUSEADDR, 1);
bind($b, sockaddr_in(68, INADDR_ANY)) or die "bind 68: $!";
send($b, pkt(1, "\0" x 4), 0, sockaddr_in(67, INADDR_BROADCAST));
my ($offer, $oo) = wait_reply($b, 2);
unless ($offer) { print "no offer\n"; exit 0 }
die "offer without PXEClient\n" unless ($oo->{60} // '') eq 'PXEClient';
die "offer does not echo the GUID\n" unless ($oo->{97} // '') eq $guid;
my $server = substr($offer, 20, 4);   # siaddr

socket(my $u, PF_INET, SOCK_DGRAM, 17) or die $!;
bind($u, sockaddr_in(4011, $me)) or die "bind 4011: $!";
send($u, pkt(3, $me), 0, sockaddr_in(4011, $server));
my ($ack) = wait_reply($u, 5);
unless ($ack) { print "offer no-ack\n"; exit 0 }
(my $file = substr($ack, 108, 128)) =~ s/\0.*//s;
(my $sname = substr($ack, 44, 64)) =~ s/\0.*//s;
die "ack sname '$sname' is not the server address\n" unless $sname eq inet_ntoa($server);
my $out = "offer ack $file";
if ($mode) {
    tftp($file, 0, 0, 1); tftp($file);
    if ($mode eq 'refuse') { print "$out\n"; exit 0 }
}
if ($file !~ /^wdsmgfw/) {
    winpe() if $mode eq 'install';
    print "$out\n"; exit 0;
}
# WDS's network boot program asks again, with option 250 (the bytes wdsmgfw.efi sends).
my $o250 = pack('H*', '0c01000d020800010200070e0100ff');
send($u, pkt(3, $me, pack('CC', 250, length $o250) . $o250), 0, sockaddr_in(4011, $server));
my ($ack2, $ao) = wait_reply($u, 5);
unless ($ack2) { print "offer ack $file no-handoff\n"; exit 0 }
die "handoff without option 250\n" unless defined $ao->{250};
die "handoff option 252 is not \\Boot\\BCD\n" unless ($ao->{252} // '') eq "\\Boot\\BCD\0";
(my $file2 = substr($ack2, 108, 128)) =~ s/\0.*//s;
$out .= " handoff $file2";
if ($mode) {
    tftp($file2, 0, 0, 1); tftp($file2);
    winpe() if $mode eq 'install';
}
print "$out\n";

sub winpe {
    tftp('\\boot\\bcd');
    $out .= ' winpe ' . tftp('\\sources\\boot.wim', 1456, 16);
}

# tftp NAME [BLKSIZE WINDOW PROBE] -> MD5 of the file. PROBE: learn the size, then abort.
sub tftp {
    my ($name, $blk, $win, $probe) = @_;
    $blk ||= 512; $win ||= 1;
    socket(my $t, PF_INET, SOCK_DGRAM, 17) or die $!;
    bind($t, sockaddr_in(0, $me)) or die "bind: $!";
    my $opts = '';
    $opts .= "tsize\0" . "0\0" if $probe;
    $opts .= "blksize\0$blk\0" if $blk != 512;
    $opts .= "windowsize\0$win\0" if $win != 1;
    send($t, pack('n', 1) . "$name\0octet\0$opts", 0, sockaddr_in(69, $server));
    my ($peer, $data, $last, $tries) = (undef, '', 0, 0);
    my $ack = sub { send($t, pack('nn', 4, $last & 0xffff), 0, $peer) };
    while (1) {
        my $rin = ''; vec($rin, fileno($t), 1) = 1;
        unless (select(my $r = $rin, undef, undef, 1)) {
            die "tftp $name: timed out\n" if ++$tries > 5 || !$peer;
            $ack->(); next;
        }
        $peer = recv($t, my $p, 65536, 0); $tries = 0;
        my $op = unpack('n', $p);
        die "tftp $name: error " . substr($p, 4) . "\n" if $op == 5;
        if ($op == 6) {   # OACK: the server took our options
            if ($probe) { send($t, pack('nn', 5, 0) . "User aborted the transfer\0", 0, $peer); return }
            $ack->(); next;
        }
        next unless $op == 3;
        my $n = unpack('n', substr($p, 2, 2));
        if ($n != (($last + 1) & 0xffff)) { $ack->(); next }   # out of order: ask again from the last good block
        $data .= substr($p, 4); $last++;
        my $end = length($p) - 4 < $blk;
        $ack->() if $end || $last % $win == 0;
        last if $end;
    }
    require Digest::MD5;
    return Digest::MD5::md5_hex($data);
}
