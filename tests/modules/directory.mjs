try { await import('./lib'); } catch (e) { console.log(e.name, e.message.replace(/'[^']*\//g, "'")); }
