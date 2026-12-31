undef $/;
sub changed {
	my ($file, $change) = @_;
	open my $in, "<", $file or die; my $text = <$in>; close $in;
	my $was = $text; $change->() for $text;
	die "$file has changed\n" if $text eq $was;
	open my $out, ">", $file or die; print $out $text; close $out;
}
my $n = 0;
changed("src/day/raw.dream", sub {
	s/(pub fn atom_(\w+)(<T: Int \+ Copy>)?\(at: u64[^{]*?)\{\s*(.*?)\s*\}(?=\n\n|\n\z)/
		my ($head, $name, $of, $act) = ($1, $2, $3, $4); $n++;
		my $order = $name =~ m{^(peek|put_nth)$} ? 0 : $act =~ m{SWAP, (\w+)>} ? $1 : $act =~ m{atomic_replace<u64, (\w+)>} ? $1 : 4;
		my $given = $name =~ m{load} ? 0 : $order;
		my $taken = $name =~ m{store} ? 0 : $order;
		my $where = $name =~ m{_nth$} ? "at +% i *% bytes" : "at";
		my $bytes = $of ? "size_of<T>() as u64" : "8u64";
		"$head\{\n    let bytes = $bytes\n    own_before($where, bytes, $given as u32)\n    let x_seen = $act\n    own_after($where, $taken as u32)\n    x_seen\n}"
	/gse;
	$_ .= "\nfn own_before(at: u64, bytes: u64, order: u32) { foreign<(u64, u64, u32), ()>(\"own_before\", (at, bytes, order)) }\nfn own_after(at: u64, order: u32) { foreign<(u64, u32), ()>(\"own_after\", (at, order)) }\nuse std.intrinsics.foreign\n";
});
die "$n atoms\n" if $n != 13;
changed("src/day/stop.dream", sub {
	my $n = s/ atomic_add, atomic_cas, atomic_load, atomic_store, atomic_sub,//;
	$n += s/^use day\.raw\.\{/use day.raw.{atom_add, atom_replace, atom_sub, /m;
	die "stop.dream asks for its atoms in another way\n" if $n != 2;
	$_ .= "\nfn at_of<T>(at: ptr<T>) -> u64 { at.address() as u64 }\n";
	$_ .= "fn atomic_load<T: Int + Copy>(at: ptr<T>) -> T { atom_load<T>(at_of(at)) }\n";
	$_ .= "fn atomic_store<T: Int + Copy>(at: ptr<T>, x: T) { atom_store<T>(at_of(at), x) }\n";
	$_ .= "fn atomic_add<T: Int + Copy>(at: ptr<T>, x: T) -> T { atom_add<T>(at_of(at), x) }\n";
	$_ .= "fn atomic_sub<T: Int + Copy>(at: ptr<T>, x: T) -> T { atom_sub<T>(at_of(at), x) }\n";
	$_ .= "fn atomic_cas<T: Int + Copy>(at: ptr<T>, was: T, x: T) -> (T, bool) { atom_replace<T>(at_of(at), was, x) }\n";
});
changed("engine/older.c", sub { s/(int own_called_at_thread_end\([^\n]*\{\n)/$1\ttold_block_of_the_runtime(block);\n/ });
changed("src/day/fuse.dream", sub {
	my $n = 0;
	s/use std\.intrinsics\.\{atomic_peek, atomic_put\}/use day.raw.{atom_peek, atom_put_nth}/ and $n++;
	$n += s/atomic_put\(fuses\(\), /atom_put_nth<u64>(fuses().address() as u64, 0, /g;
	$n += s/atomic_peek\(fuses\(\)\)/atom_peek<u64>(fuses().address() as u64)/g;
	die "fuse.dream asks $n times\n" if $n != 4 || /atomic_/;
});
