import fn from './lib/default_fn.mjs';
import cls from './lib/default_class.mjs';
import expr, { early } from './lib/default_expr.mjs';
import gen from './lib/default_gen.mjs';
import named, { named as alsoNamed } from './lib/default_named.mjs';
console.log(fn.name, fn(), cls.name, new cls().m(), expr.name, expr(), early, [...gen()].join(), gen.name);
console.log(named.name, named(), alsoNamed(), named === alsoNamed);
