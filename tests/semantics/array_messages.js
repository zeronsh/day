function L(f){try{print(f())}catch(e){print(String(e))}}
L(()=>[1].map("x"));L(()=>[1].sort("x"));L(()=>Array.from([1],"x"));L(()=>[].values().map("x"));L(()=>[1].values().flatMap(x=>"q").next());
L(()=>Iterator.zip("s"));L(()=>Iterator.zip([1],"o"));L(()=>Iterator.zip(["a"]));L(()=>Iterator.concat("s"));L(()=>Iterator.zip([],{mode:"longest",padding:"p"}));
L(()=>Iterator.prototype.map.call("s",x=>x));L(()=>Iterator.prototype.take.call([].values(),"abc"));L(()=>Iterator.from(5));L(()=>Iterator.from({[Symbol.iterator](){return "x"}}));
L(()=>{for(const x of {[Symbol.iterator](){return {next(){return "r"}}}});});L(()=>{for(const x of {[Symbol.iterator]:"f"});});L(()=>{[...5]});L(()=>{let {a}=null});
L(()=>{for(const x of {[Symbol.iterator](){return {next(){return {}},return(){return "z"}}}})break});
L(()=>Iterator.from({next:"n"}).next());L(()=>Array.fromAsync("abc","m").catch(e=>print(String(e))));L(()=>({}).x.map());L(()=>[].reduce("s"));L(()=>[].concat.call(null));L(()=>new Array(-1));L(()=>[].with(3,1));L(()=>[].flatMap("s"));L(()=>[].find(Symbol("k")));L(()=>Array.from({[Symbol.iterator]:"i"}));L(()=>[].toSorted("i"));
L(()=>Iterator.prototype[Symbol.dispose].call("s"));L(()=>[].values().next.call("s"));L(()=>[].values().map(x=>x).next.call("s"));L(()=>[].values().map(x=>x).return.call("s"));L(()=>Iterator.zipKeyed("s"));L(()=>Iterator.zipKeyed({a:"s"}));L(()=>[].values().chunks("s"));L(()=>[].values().windows(1,"s"));L(()=>[].values().includes(1,"s"));L(()=>[1].values().join({}));L(()=>[].values().take(NaN));
