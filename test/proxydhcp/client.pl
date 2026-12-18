#!/usr/bin/perl
# Test client for wimguardium-proxydhcp: plays a PXE firmware's proxy-DHCP exchange.
# Usage: client.pl MAC ARCH  -> prints "offer ack FILE", "offer no-ack" or "no offer". When FILE is
# WDS's network boot program (wdsmgfw*.efi) it plays that program too: a second request with
# option 250, whose answer must carry options 250 and 252 -> "offer ack FILE handoff FILE2".
use strict;
use warnings;
use Socket qw(:DEFAULT inet_aton inet_ntoa);

my ($mac, $arch) = @ARGV;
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
bind($u, sockaddr_in(4011, INADDR_ANY)) or die "bind 4011: $!";
send($u, pkt(3, inet_aton('10.99.0.2')), 0, sockaddr_in(4011, $server));
my ($ack) = wait_reply($u, 5);
unless ($ack) { print "offer no-ack\n"; exit 0 }
(my $file = substr($ack, 108, 128)) =~ s/\0.*//s;
(my $sname = substr($ack, 44, 64)) =~ s/\0.*//s;
die "ack sname '$sname' is not the server address\n" unless $sname eq inet_ntoa($server);
if ($file !~ /^wdsmgfw/) { print "offer ack $file\n"; exit 0 }
# WDS's network boot program asks again, with option 250 (the bytes wdsmgfw.efi sends).
my $o250 = pack('H*', '0c01000d020800010200070e0100ff');
send($u, pkt(3, inet_aton('10.99.0.2'), pack('CC', 250, length $o250) . $o250), 0, sockaddr_in(4011, $server));
my ($ack2, $ao) = wait_reply($u, 5);
unless ($ack2) { print "offer ack $file no-handoff\n"; exit 0 }
die "handoff without option 250\n" unless defined $ao->{250};
die "handoff option 252 is not \\Boot\\BCD\n" unless ($ao->{252} // '') eq "\\Boot\\BCD\0";
(my $file2 = substr($ack2, 108, 128)) =~ s/\0.*//s;
print "offer ack $file handoff $file2\n";
