.pragma library

function isInternalPanel(m) {
    return !!m && /^(eDP|LVDS|DSI)[-0-9]/i.test(m.name);
}

function internal(outputs) {
    if (!outputs || !outputs.length) return null;
    return outputs.find(isInternalPanel) || outputs.find(m => m.focused) || outputs[0];
}

function enabled(m) {
    return !!m && m.disabled !== true && m.width > 0 && m.height > 0;
}

function external(outputs) {
    if (!outputs || !outputs.length) return [];
    const primary = internal(outputs);
    if (!primary) return [];
    return outputs.filter(m => m.name !== primary.name);
}

function hasLaptopPanel(outputs) {
    return !!(outputs && outputs.some(isInternalPanel));
}

function mirrored(m, source) {
    if (!m || !source || m.mirrorOf === undefined || m.mirrorOf === null) return false;
    return String(m.mirrorOf) === source.name
           || (source.id !== undefined && source.id !== null && String(m.mirrorOf) === String(source.id));
}

function mode(outputs, target) {
    const i = internal(outputs);
    if (!i) return -1;
    const e = outputs.find(m => m.name === target);
    const others = external(outputs).filter(enabled);
    if (enabled(i) && !others.length) return 0;
    if (!enabled(i) && enabled(e) && others.length === 1) return 3;
    if (enabled(i) && enabled(e) && others.length === 1) {
        if (mirrored(e, i)) return 1;
        const w = ((i.transform || 0) % 2 ? i.height : i.width) / (i.scale || 1);
        if ((!e.mirrorOf || e.mirrorOf === "none") && Math.abs(e.x - i.x - w) < 2 && e.y === i.y) return 2;
    }
    return -1;
}

function safeName(s) {
    if (!/^[A-Za-z0-9_.:-]+$/.test(s)) throw Error("Invalid connector");
    return s;
}

function spec(m, changes) {
    const s = { output: safeName(m.name) };
    Object.assign(s, changes);
    if (changes.disabled === false && !enabled(m)) {
        const candidate = m.width > 0 && m.refreshRate > 0
                          ? (m.width + "x" + m.height + "@" + m.refreshRate)
                          : ((m.availableModes || [])[0]);
        if (candidate && !/^\d+x\d+@[\d.]+(?:Hz)?$/.test(candidate)) throw Error("Invalid mode");
        s.mode = candidate ? candidate.replace(/Hz$/, "") : "preferred";
        s.scale = m.scale > 0 ? m.scale : 1;
        s.transform = m.transform || 0;
    }
    return s;
}

function lua(s) {
    const parts = Object.keys(s).map(function(k) {
        return k + "=" + (typeof s[k] === "string" ? JSON.stringify(s[k]) : String(s[k]));
    });
    return "hl.monitor({" + parts.join(",") + "})";
}

function Controller(io) {
    this.io = io;
    this.serial = 0;
    this.busy = false;
}

Controller.prototype.cancel = function() {
    ++this.serial;
};

Controller.prototype.apply = function(choice, target) {
    this.cancel();
    if (this.busy) return Promise.reject(Error("Display change in progress; try again shortly"));
    const self = this;
    const ticket = this.serial;
    const io = this.io;
    this.busy = true;

    function fresh() {
        return io.query().then(function(o) {
            if (ticket !== self.serial) throw Error("Display request cancelled");
            return o;
        });
    }

    function change(s, predicate) {
        function check(n) {
            return fresh().then(function(o) {
                if (predicate(o)) return o;
                if (!n) throw Error("Display did not reach requested state");
                return io.delay(150).then(function() { return check(n - 1); });
            });
        }
        return fresh().then(function() { return io.set(s); }).then(function() { return check(20); });
    }

    let panelName = "";
    let panelPosition = "0x0";
    return fresh().then(function(o) {
        const i = internal(o);
        panelName = i && i.name;
        panelPosition = i ? ((i.x || 0) + "x" + (i.y || 0)) : "0x0";
        if (!i) throw Error("No primary display identified");
        if (choice !== 0 && !external(o).some(m => m.name === target)) {
            throw Error("Selected external display disconnected");
        }
        return choice === 3
               ? o
               : change(spec(i, { disabled: false, mirror: "", position: (i.x || 0) + "x" + (i.y || 0) }), function(a) {
                     return enabled(internal(a));
                 });
    }).then(function(o) {
        if (choice === 0) return o;
        const i = internal(o);
        const e = o.find(m => m.name === target);
        if (!e) throw Error("Selected external display disconnected");
        const width = ((i.transform || 0) % 2 ? i.height : i.width) / (i.scale || 1);
        return change(spec(e, {
            disabled: false,
            mirror: choice === 1 ? i.name : "",
            position: choice === 2 ? (Math.round(i.x + width) + "x" + i.y) : ((e.x || 0) + "x" + (e.y || 0))
        }), function(a) {
            const dest = a.find(m => m.name === target);
            return enabled(dest) && (choice === 1 ? mirrored(dest, internal(a)) : (!dest.mirrorOf || dest.mirrorOf === "none"));
        });
    }).then(function(o) {
        if (choice !== 2) return o;
        return change({ output: panelName, position: panelPosition }, function(a) {
            const i = internal(a);
            return i && (i.x + "x" + i.y) === panelPosition;
        }).then(function(a) {
            const i = internal(a);
            const width = ((i.transform || 0) % 2 ? i.height : i.width) / (i.scale || 1);
            return change({ output: target, position: Math.round(i.x + width) + "x" + i.y }, function(b) {
                return mode(b.filter(m => !external(b).includes(m) || m.name === target), target) === 2;
            });
        });
    }).then(function(o) {
        const victims = o.filter(function(m) {
            return (choice === 3 && m.name === panelName)
                   || (external(o).includes(m) && (choice === 0 || m.name !== target));
        });
        return victims.reduce(function(chain, victim) {
            return chain.then(fresh).then(function(a) {
                const destination = choice === 0 ? internal(a) : a.find(m => m.name === target);
                if (!enabled(destination)) throw Error("Destination disconnected; keeping remaining displays");
                const live = a.find(m => m.name === victim.name);
                return enabled(live)
                       ? change({ output: safeName(live.name), disabled: true }, function(b) {
                             return !enabled(b.find(m => m.name === live.name));
                         })
                       : a;
            });
        }, Promise.resolve(o));
    }).then(fresh).then(function(o) {
        if (mode(o, target) !== choice) throw Error("Resulting arrangement differs from request");
        return o;
    }).catch(function(error) {
        return io.query().then(function(o) {
            const i = internal(o);
            return i && !o.some(enabled) ? io.set(spec(i, { disabled: false, mirror: "" })) : null;
        }).then(function() { throw error; });
    }).then(function(o) {
        self.busy = false;
        return o;
    }, function(error) {
        self.busy = false;
        throw error;
    });
};
