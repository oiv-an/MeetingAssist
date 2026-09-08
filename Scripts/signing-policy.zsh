# Persistent local identity. This is the public fingerprint, never a private key.
# Keep this certificate and bundle identifier unchanged when updating MeetingAssist.
typeset -gr meeting_signing_sha1="7A9004B67E85847427351C6136E37F91CF3744BD"
typeset -gr meeting_bundle_identifier="pro.ivol.meetingassist"
typeset -gr meeting_signing_requirement="identifier \"${meeting_bundle_identifier}\" and certificate leaf = H\"${meeting_signing_sha1:l}\""
