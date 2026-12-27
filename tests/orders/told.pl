undef $/;
sub changed {
	my ($file, $change) = @_;
	open my $in, "<", $file or die; my $text = <$in>; close $in;
	my $was = $text; $change->() for $text;
	die "$file has changed\n" if $text eq $was;
	open my $out, ">", $file or die; print $out $text; close $out;
}
my $n = 0;
changed("raw.dream", sub {
	s/(pub fn atom_(\w+)(<T: Int \+ Copy>)?\(at: u64[^{]*?)\{\s*(.*?)\s*\}(?=\n\n|\n\z)/
		my ($head, $name, $of, $act) = ($1, $2, $3, $4); $n++;
		my $order = $name =~ m{^(peek|put_nth)$} ? 0 : $act =~ m{SWAP, (\w+)>} ? $1 : $act =~ m{atomic_replace<u64, (\w+)>} ? $1 : 4;
		my $given = $name =~ m{load} ? 0 : $order;
		my $taken = $name =~ m{store} ? 0 : $order;
		my $where = $name =~ m{_nth$} ? "at +% i *% bytes" : "at";
		my $bytes = $of ? "size_of<T>() as u64" : "8u64";
		"$head\{\n    let bytes = $bytes\n    own_before($where, bytes, $given as u32)\n    let x_seen = $act\n    own_after($where, $taken as u32)\n    x_seen\n}"
	/gse;
	$_ .= "\nforeign \"day_own\" {\n    fn own_before(at: u64, bytes: u64, order: u32)\n        needs ()\n    fn own_after(at: u64, order: u32)\n        needs ()\n}\n";
});
die "$n atoms\n" if $n != 13;
changed("stop.dream", sub {
	s/, atomic_load, atomic_store\}/}/;
	$_ .= "\nfn atomic_load<T: Int + Copy>(at: ptr<T>) -> T { atom_load<T>(at.address() as u64) }\nfn atomic_store<T: Int + Copy>(at: ptr<T>, x: T) { atom_store<T>(at.address() as u64, x) }\n";
});
changed("older.c", sub { s/(int own_called_at_thread_end\([^\n]*\{\n)/$1\ttold_block_of_the_runtime(block);\n/ });
changed("fuse.dream", sub {
	my $n = 0;
	s/use std\.intrinsics\.\{atomic_peek, atomic_put\}/use raw.{atom_peek, atom_put_nth}/ and $n++;
	$n += s/atomic_put\(fuses\(\), /atom_put_nth<u64>(fuses().address() as u64, 0, /g;
	$n += s/atomic_peek\(fuses\(\)\)/atom_peek<u64>(fuses().address() as u64)/g;
	die "fuse.dream asks $n times\n" if $n != 4 || /atomic_/;
});
