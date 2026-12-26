# The front door's rules (front-door.nix says why). A function, so front_door_test.py can run the
# same rules on ports of its own.
{
    listen ? 3000,
    site ? 3003,
    public ? 3004,
    magic ? 8787,
    courses ? 8788,
    magicSignsIn ? false,
    magicAuth ? false,
    coursesApart ? false,
}:
let
    to = port: "127.0.0.1:${toString port}";
    only = on: text: if on then text else "";

    forMagic = only magicSignsIn ''

        		@magic {
        			path /magic /magic/*${only (!magicAuth) "\n\t\t\tnot path /magic/api/auth /magic/api/auth/*"}
        		}
        		handle @magic {
        			import own_sockets
        			import ask ${to magic}
        		}
    '';
    forCourses = only coursesApart ''

        		@courses path /courses /courses/*
        		handle @courses {
        			import own_sockets
        			import ask ${to courses}
        		}
    '';
in
''
    {
    	admin off
    	persist_config off
    	auto_https off
    	grace_period 5s
    	log {
    		# Addresses and headers can carry keys. What went wrong is in the message.
    		format filter {
    			request delete
    		}
    	}
    	servers {
    		protocols h1
    	}
    }

    # Asks a service, and marks its answer: the edge Worker takes a 502 or 503 without the mark for
    # "the rig is down", which is what the door's own errors should look like.
    (ask) {
    	# When a service doesn't say what something is, Caddy guesses, and could turn a visitor's file
    	# into a page. (Not on a 304: a browser would put it on what it has.)
    	header {
    		?Content-Type "text/plain; charset=utf-8"
    		match status 2xx 4xx 5xx
    	}
    	reverse_proxy {args[0]} {
    		header_up X-Forwarded-Host {header.X-Peckhamr-Host}
    		header_up X-Forwarded-For {header.X-Peckhamr-Client-Ip}
    		header_up X-Forwarded-Proto {header.X-Forwarded-Proto}
    		header_down X-Peckhamr-Origin 1
    		transport http {
    			compression off
    			# Shorter than the 5 seconds after which Node hangs up by itself.
    			keepalive 2s
    		}
    	}
    }

    # A browser sends a page's cookies along with a socket from any site, but says which site it was.
    # Behind the site, the site checks this.
    (own_sockets) {
    	@foreign expression `{header.Upgrade} != "" && {header.Origin} != "" && !({header.Origin} in ["https://" + {header.X-Peckhamr-Host}, "http://" + {header.X-Peckhamr-Host}])`
    	respond @foreign 403
    }

    http://:${toString listen} {
    	bind 127.0.0.1
    	route {
    		# Only the edge Worker knows the secret.
    		@secret expression `{env.ORIGIN_SECRET} != "" && {header.X-Origin-Auth} == {env.ORIGIN_SECRET}`
    		vars @secret via edge
    		@edge vars via edge
    		request_header -X-Origin-Auth

    		# Through Cloudflare, but around the Worker: off to the real address.
    		@around {
    			header Cf-Ray *
    			not vars via edge
    		}
    		redir @around https://peckhamr.com{uri} 308

    		# The Worker passes on what a visitor sends, so these never count, not even from there.
    		request_header -X-Peckhamr-Via
    		request_header -X-Peckhamr-User
    		request_header -X-Magic-Proxy-Secret
    		request_header @edge X-Peckhamr-Via edge

    		# From this machine: what the connection says, not what the headers say.
    		@here not vars via edge
    		request_header @here -X-Peckhamr-Cf
    		request_header @here X-Peckhamr-Host {hostport}
    		request_header @here X-Peckhamr-Client-Ip {remote_host}
    		request_header @here X-Forwarded-Proto https
    ${forMagic}${forCourses}
    		# Ryan's side of the site: its own addresses, the APIs, and whoever has a sign-in or a key.
    		# Everybody else gets the program that has only what's published. Something missing here
    		# doesn't leak: that program has nothing to leak.
    		@private expression `path('/cosmo', '/cosmo/*', '/status', '/status/*', '/api', '/api/*', '/magic', '/magic/*', '/studio/api', '/studio/api/*', '/blog/write', '/blog/write/*') || header_regexp('Cookie', '(^|; *)(peckhamr|magic)_session=') || header({'Authorization': '*'}) || header({'X-Auth-Key': '*'}) || header({'X-Notes-Sync-Key': '*'})`
    		handle @private {
    			# The site checks again for itself (server/site/main.ts, admit), with the secret it
    			# has anyway. Nobody else gets to see it.
    			request_header @edge X-Origin-Auth {env.ORIGIN_SECRET}
    			import ask ${to site}
    		}
    		handle {
    			import own_sockets
    			import ask ${to public}
    		}
    	}
    }
''
