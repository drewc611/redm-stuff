-- One request in, one response out, through the real rs_bridge handler. See bots/test/staff.test.js.
package.path = 'tests/?.lua;' .. package.path
local json = require('dkjson')
local request = json.decode(io.read('a'))
local C = require('bridge_env')()
C.convars.rs_bridge_token = request.token
io.write(json.encode(C.request(request)))
