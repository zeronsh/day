var table = {}, hash = 0;
for (var i = 0; i < 300000; i++) { var k = "name" + (i % 5000); table[k] = "value " + i + k; var got = table["name" + (i * 7 % 5000)]; if (got !== undefined) hash = (hash + got.length) | 0; }
print(hash);
