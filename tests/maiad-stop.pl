#!/usr/bin/perl
# maiad-stop.pl: maiad's main process ends after its children, so that a
# maiad started as soon as it is gone finds the port free.
#
#   perl tests/maiad-stop.pl [MAIAD]
#
# The hooks that see to it are taken out of maiad (files/maiad, or the one
# named) and run here in a small server of the test's own, with this system's
# Net::Server: three children, of which one is busy when the main process is
# told to stop, and goes on for 3 seconds; then one that misses the signal, as
# a child that is about to wait for a connection can; and then one that does
# not stop by itself at all, and is killed after 30. Nothing is sent anywhere,
# and it needs no root. It exits with the number of failed checks.
use strict; use warnings;
use FindBin; use IO::Socket::INET; use POSIX ();
use Net::Server;

my $maiad = $ARGV[0] || "$FindBin::Bin/../files/maiad";
my $failures = 0;
sub ok   { print "ok   - @_\n" }
sub fail { print "FAIL - @_\n"; $failures++ }
$| = 1;

open(my $f, '<', $maiad) or die "$maiad: $!\n";
my $code = do { local $/; <$f> };
close $f;
my ($hooks) = $code =~ /\n(sub pre_server_close_hook \{.*?\n\}\n+sub post_child_cleanup_hook \{.*?\n\}\n)/s;
defined $hooks or die "$maiad: the hooks are not where they were\n";

package MaiaStop;
use Net::Server::PreForkSimple;
our @ISA = qw(Net::Server::PreForkSimple);
our ($busy, $misses);
sub do_log { my ($level, $text) = @_; print STDERR "$text\n" }
sub write_to_log_hook { my ($self, $level, $text) = @_; chomp $text; print STDERR "$text\n" if $text =~ /connect to TCP/ }
# (as a child in the middle of something is: the signal waits, from before
# the test hears that it is busy)
sub process_request {
    if ($misses) {
        my $ends = $SIG{TERM};
        $SIG{TERM} = sub { $SIG{TERM} = $ends };
        print "busy $$\r\n";
        sleep 1 for 1 .. $busy;
        return;
    }
    POSIX::sigprocmask(POSIX::SIG_BLOCK(), POSIX::SigSet->new(POSIX::SIGTERM()));
    my $end = time + $busy;
    print "busy $$\r\n";
    select(undef, undef, undef, 0.2) while time < $end;
    POSIX::sigprocmask(POSIX::SIG_UNBLOCK(), POSIX::SigSet->new(POSIX::SIGTERM()));
}
eval "$hooks 1" or die "$maiad: $@";
package main;

# (a port that nothing uses)
my $free = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', Proto => 'tcp') or die "no port: $!\n";
my $port = $free->sockport; close $free;

sub start {
    ($MaiaStop::busy, $MaiaStop::misses) = @_;
    my $pid = fork(); defined $pid or die "fork: $!\n";
    if (!$pid) {
        MaiaStop->run(port => ["$port/tcp"], host => '127.0.0.1', max_servers => 3, max_requests => 10,
            no_close_by_child => 1, no_client_stdout => 0, log_level => 2);
        POSIX::_exit(1);
    }
    return $pid;
}
sub call {
    for (1 .. 50) {
        my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 5);
        my $said = $s ? <$s> : undef;
        return ($s, $1) if defined $said && $said =~ /^busy (\d+)/;
        select(undef, undef, undef, 0.1);
    }
    return;
}

for (['busy for 3 more seconds', 3, 0, 2, 10], ['that misses the signal', 60, 1, 1, 10],
     # (30 seconds; one of the test's virtual machines took 52 for it)
     ['that does not stop', 100, 0, 29, 80]) {
    my ($what, $busy, $misses, $least, $most) = @$_;
    my $main = start($busy, $misses);
    my ($s, $child) = call();
    if (!$child) { fail("the test's server does not answer on port $port"); kill('KILL', $main); waitpid($main, 0); next }
    my $began = time;
    kill('TERM', $main); waitpid($main, 0);
    my $took = time - $began;
    if (kill(0, $child)) { fail("with a child $what, the main process ended after $took seconds, before it"); kill('KILL', $child); sleep 1 }
    elsif ($took < $least || $took > $most) { fail("with a child $what, the main process ended after $took seconds") }
    else { ok("with a child $what, the main process ended after it, in $took seconds") }
    close $s;
    # the next one, at once, as in a restart
    my $next = start(0, 0);
    my (undef, $answers) = call();
    if ($answers) { ok('and the next one has the port at once') }
    else { fail("the next one does not answer on port $port") }
    kill('TERM', $next); waitpid($next, 0);
}
exit $failures;
