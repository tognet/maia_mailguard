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
# not stop by itself at all, and is killed after 30. And the signal comes while
# the children are being started: right after fork() has made one, before
# Net::Server has noted it. Nothing is sent anywhere, and it needs no root. It
# exits with the number of failed checks.
use strict; use warnings;
use FindBin; use IO::Socket::INET; use POSIX (); use Time::HiRes ();
# (the clock of a virtual machine can be set back or forward meanwhile)
sub now { return int(Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC())) }
# the signal to stop, as soon as the main process has made its $stop_at'th
# child; and the children, in a file
our ($stop_at, $made) = (0, "/tmp/maiad-stop.$$");
BEGIN {
    *CORE::GLOBAL::fork = sub {
        my $pid = CORE::fork();
        if ($stop_at && defined $pid) {
            if (!$pid) { open(my $m, '>>', $made); print $m "$$\n"; close $m }
            elsif (!--$stop_at) { kill('TERM', $$) }
        }
        return $pid;
    };
}
use Net::Server;

my $maiad = $ARGV[0] || "$FindBin::Bin/../files/maiad";
my $failures = 0;
sub ok   { print "ok   - @_\n" }
sub fail { print "FAIL - @_\n"; $failures++ }
$| = 1;

open(my $f, '<', $maiad) or die "$maiad: $!\n";
my $code = do { local $/; <$f> };
close $f;
my @hooks = $code =~ /\n(sub (?:run_n_children|maia_signals_on|pre_server_close_hook|post_child_cleanup_hook) \{.*?\n\}\n)/sg;
my ($init) = $code =~ /\n(sub child_init_hook \{.*?\n\}\n)/s;
@hooks == 4 && defined $init && $init =~ /^  \$self->maia_signals_on;/m or die "$maiad: the hooks are not where they were\n";
my $hooks = join("\n", @hooks);

package MaiaStop;
use Net::Server::PreForkSimple;
our @ISA = qw(Net::Server::PreForkSimple);
our ($busy, $misses);
sub do_log { my ($level, $text) = @_; print STDERR "$text\n" }
sub child_init_hook { $_[0]->maia_signals_on }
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
    my $end = main::now() + $busy;
    print "busy $$\r\n";
    select(undef, undef, undef, 0.2) while main::now() < $end;
    POSIX::sigprocmask(POSIX::SIG_UNBLOCK(), POSIX::SigSet->new(POSIX::SIGTERM()));
}
eval "$hooks 1" or die "$maiad: $@";
package main;

# (a port that nothing uses)
my $free = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', Proto => 'tcp') or die "no port: $!\n";
my $port = $free->sockport; close $free;

sub start {
    ($MaiaStop::busy, $MaiaStop::misses) = @_;
    my $at = $_[2];
    my $pid = fork(); defined $pid or die "fork: $!\n";
    if (!$pid) {
        $stop_at = $at || 0;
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
     # (30 seconds, and more where the machine is slow)
     ['that does not stop', 100, 0, 29, 80]) {
    my ($what, $busy, $misses, $least, $most) = @$_;
    my $main = start($busy, $misses);
    my ($s, $child) = call();
    if (!$child) { fail("the test's server does not answer on port $port"); kill('KILL', $main); waitpid($main, 0); next }
    my $began = now();
    kill('TERM', $main); waitpid($main, 0);
    my $took = now() - $began;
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
# told to stop while it starts its three children
for my $at (1 .. 3) {
    unlink $made;
    my $main = start(0, 0, $at);
    waitpid($main, 0);
    my @children = do { open(my $m, '<', $made) or die "$made: $!\n"; map { chomp; $_ } <$m> };
    my @left = grep { kill(0, $_) } @children;
    if (!@children) { fail("told to stop after child $at: the test's server made none") }
    elsif (@left) { fail("told to stop as soon as child $at was made, the main process ended before " . (@left == 1 ? 'one of them' : scalar(@left) . ' of them')); kill('KILL', @left) }
    else { ok("told to stop as soon as child $at was made, the main process ended after all of them") }
    my $next = start(0, 0);
    my (undef, $answers) = call();
    if ($answers) { ok('and the next one has the port at once') }
    else { fail("the next one does not answer on port $port") }
    kill('TERM', $next); waitpid($next, 0);
}
unlink $made;
exit $failures;
