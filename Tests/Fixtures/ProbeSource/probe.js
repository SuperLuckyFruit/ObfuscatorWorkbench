// ObjC selector referenced by bridge
var orchardSelector = "countOrchardPebbles:";
function describeOrchard(pebbleCount) {
    return "pebbles:" + String(pebbleCount);
}
console.log(describeOrchard(7));
