Object.create(Array.prototype);
Array.prototype.length=4294967295;
console.log(Array.prototype[3], Array.prototype[77777], Array.prototype.length);
Array.prototype.length=0; console.log([].length, [,1][0]);
