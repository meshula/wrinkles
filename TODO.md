# Wrinkles TODO List

## Todo list

* [ ] animated parameters: we need a way to specify a thing on a node is within a
      temporal space, so that temporal parameters can be warped by the correct set
      of temporal transformations
* [x] flatbuffers-less implementation of tlb (or prune tlb from the library)
* [ ] Curves
    * [ ] wrapping up and making separate the curve library might be nice
    * [ ] including other basis functions than bezier, IE catmull-rom or hermite
    * [ ] remove the two/three point approximations from the library.  Maybe
      its even a curve library which contains a bezier specific sublibrary
* [ ] projection.zig:
    * [ ] The unit tests at this point are from several generations of the code.
      We should do a cleanup/simplify pass on them. They can probably be pruned or
      orthogonalized.
    * [ ] ??? comments are weird
* [ ] early version of the formatter left behind some weirdly formatted
  comments, with a single word on a line
* [ ] 0.5 offset todo in sampling
* [x] fix CLI program docstrings with `-` instead of `_` between words
* [ ] ImageSequenceReference: currently only a frame step of 1 is supported
* [ ] specification
* [ ] Look at the example programs and potentially clean them up
* [ ] projecting into an attribute space
    * [ ] serialization
    * [ ] api

## Questions

* [ ] QUESTION: should projections return an optional instead of an error?
  Referring to project_*_cd for example, when no projection is possible?  
    * src/opentimelineio/references.zig:626
* [ ] Are there good NTSC examples?  projecting to/from NTSC spaces,
  demonstrating the skew, etc.  I think the highlevel test suite has one, but
  a simple stack of tests could be helpful - a single clip up to a warp and so
  on.
* [ ]  what if not beziers internally but instead b-splines with bezier
      interfaces
* [ ] would a serialized file updater/checker make sense?  otio-update or
  otio-lint as a general thing?
* [ ] I see several mentions of wanting support for acyclic/held frames in the
  sampling library... is that there?  We definitely want a way to support that.
* [ ] check for non-ordinate `f32` usage, make sure that those are valid.
* [ ] Josh had this idea of decomposing base objects into super generic
  Composition objects.  It kind of is like Nick's lispy thing of compositions
  can be sequential or simultaneous.  The thing is, I think we _want_ to have
  a real schema on top of that.  Does it benefit us to back out onto those
  kinds of abstract objects?

## Other demonstrators

* USD + OTIO (where clips point at USD files, render out a playblast)

## GUI apps (<- move this to the wrinkles-gui-app repo)

* [ ] new studiola based-basecode
* [ ] lets think through a good demonstrator, based on the slides
* [ ] Raven recode against this tooling?

