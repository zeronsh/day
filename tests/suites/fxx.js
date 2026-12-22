var $float = new Float64Array(1), $words = new Uint32Array($float.buffer);
function $bits(x) {
  $float[0] = x;
  return ($words[1].toString(16).padStart(8, "0") + $words[0].toString(16).padStart(8, "0")).toUpperCase();
}
function $check(text) {
  var literals = [], wanted = [];
  for (var line of text.split("\n")) {
    var bits = line.slice(0, 16), number = line.slice(17);
    var value = Number(number);
    if ($bits(value) !== bits) throw new Error("Number(" + number.slice(0, 200) + ") gives " + $bits(value) + ", not " + bits);
    if ($bits(parseFloat(number)) !== bits) throw new Error("parseFloat(" + number.slice(0, 200) + ") gives " + $bits(parseFloat(number)) + ", not " + bits);
    if ($bits(Number(String(value))) !== bits) throw new Error("String(" + number.slice(0, 200) + ") does not round trip");
    if (/^(0|[1-9]\d*)?\.?\d*([eE][-+]?\d+)?$/.test(number) && !/^0\d/.test(number)) { literals.push(number); wanted.push(bits); }
  }
  for (var i = 0; i < literals.length; i += 1000) {
    var values = (0, eval)("[" + literals.slice(i, i + 1000).join(",") + "]");
    for (var k = 0; k < values.length; k++) if ($bits(values[k]) !== wanted[i + k]) throw new Error("literal " + literals[i + k].slice(0, 200) + " gives " + $bits(values[k]) + ", not " + wanted[i + k]);
  }
}
