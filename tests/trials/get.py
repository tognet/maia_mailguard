import ssl, sys, urllib.request
c = ssl.create_default_context(); c.check_hostname = False; c.verify_mode = ssl.CERT_NONE
try:
    print(urllib.request.urlopen(sys.argv[1], timeout=60, context=c).read().decode("utf-8", "replace"))
except Exception as e:
    print("%s: %s" % (sys.argv[1], e))
