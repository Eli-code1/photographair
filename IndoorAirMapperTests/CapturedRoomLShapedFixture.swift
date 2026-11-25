import Foundation

/// Audit TEST-4: a made-up L-shaped room in RoomPlan's own file format (six walls, a door that stands open, a window,
/// an opening, a floor, a table and a storage unit). Task 100: kept here as text rather than read from a file beside
/// the tests: a simulator on this Mac may not read the Downloads folder the worktree is in (iPadOS's privacy for
/// Downloads), and the unit test target has no resources (Scripts/fix-project.py).
enum CapturedRoomLShapedFixture {
    static let json = #"""
{
 "story": 0,
 "version": 2,
 "walls": [
  {
   "story": 0,
   "category": {
    "wall": {}
   },
   "completedEdges": [],
   "identifier": "A1000000-0000-4000-8000-000000000001",
   "parentIdentifier": null,
   "transform": [
    1.0,
    0,
    0.0,
    0,
    0,
    1,
    0,
    0,
    -0.0,
    0,
    1.0,
    0,
    3.0,
    1.25,
    0.0,
    1
   ],
   "dimensions": [
    6.0,
    2.5,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "high": {}
   }
  },
  {
   "story": 0,
   "category": {
    "wall": {}
   },
   "completedEdges": [],
   "identifier": "A1000000-0000-4000-8000-000000000002",
   "parentIdentifier": null,
   "transform": [
    0.0,
    0,
    1.0,
    0,
    0,
    1,
    0,
    0,
    -1.0,
    0,
    0.0,
    0,
    6.0,
    1.25,
    1.5,
    1
   ],
   "dimensions": [
    3.0,
    2.5,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "high": {}
   }
  },
  {
   "story": 0,
   "category": {
    "wall": {}
   },
   "completedEdges": [],
   "identifier": "A1000000-0000-4000-8000-000000000003",
   "parentIdentifier": null,
   "transform": [
    -1.0,
    0,
    0.0,
    0,
    0,
    1,
    0,
    0,
    -0.0,
    0,
    -1.0,
    0,
    5.0,
    1.25,
    3.0,
    1
   ],
   "dimensions": [
    2.0,
    2.5,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "high": {}
   }
  },
  {
   "story": 0,
   "category": {
    "wall": {}
   },
   "completedEdges": [],
   "identifier": "A1000000-0000-4000-8000-000000000004",
   "parentIdentifier": null,
   "transform": [
    0.0,
    0,
    1.0,
    0,
    0,
    1,
    0,
    0,
    -1.0,
    0,
    0.0,
    0,
    4.0,
    1.25,
    4.0,
    1
   ],
   "dimensions": [
    2.0,
    2.5,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "high": {}
   }
  },
  {
   "story": 0,
   "category": {
    "wall": {}
   },
   "completedEdges": [],
   "identifier": "A1000000-0000-4000-8000-000000000005",
   "parentIdentifier": null,
   "transform": [
    -1.0,
    0,
    0.0,
    0,
    0,
    1,
    0,
    0,
    -0.0,
    0,
    -1.0,
    0,
    2.0,
    1.25,
    5.0,
    1
   ],
   "dimensions": [
    4.0,
    2.5,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "high": {}
   }
  },
  {
   "story": 0,
   "category": {
    "wall": {}
   },
   "completedEdges": [],
   "identifier": "A1000000-0000-4000-8000-000000000006",
   "parentIdentifier": null,
   "transform": [
    0.0,
    0,
    -1.0,
    0,
    0,
    1,
    0,
    0,
    1.0,
    0,
    0.0,
    0,
    0.0,
    1.25,
    2.5,
    1
   ],
   "dimensions": [
    5.0,
    2.5,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "high": {}
   }
  }
 ],
 "doors": [
  {
   "story": 0,
   "category": {
    "door": {
     "isOpen": true
    }
   },
   "identifier": "A1000000-0000-4000-8000-000000000011",
   "completedEdges": [],
   "parentIdentifier": "A1000000-0000-4000-8000-000000000001",
   "transform": [
    1.0,
    0,
    0.0,
    0,
    0,
    1,
    0,
    0,
    -0.0,
    0,
    1.0,
    0,
    2.0,
    1.0,
    0.0,
    1
   ],
   "dimensions": [
    0.9,
    2.0,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "medium": {}
   }
  }
 ],
 "windows": [
  {
   "story": 0,
   "category": {
    "window": {}
   },
   "identifier": "A1000000-0000-4000-8000-000000000012",
   "completedEdges": [],
   "parentIdentifier": "A1000000-0000-4000-8000-000000000006",
   "transform": [
    0.0,
    0,
    -1.0,
    0,
    0,
    1,
    0,
    0,
    1.0,
    0,
    0.0,
    0,
    0.0,
    1.5,
    2.5,
    1
   ],
   "dimensions": [
    1.2,
    1.0,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "high": {}
   }
  }
 ],
 "openings": [
  {
   "story": 0,
   "category": {
    "opening": {}
   },
   "identifier": "A1000000-0000-4000-8000-000000000013",
   "completedEdges": [],
   "parentIdentifier": "A1000000-0000-4000-8000-000000000004",
   "transform": [
    0.0,
    0,
    1.0,
    0,
    0,
    1,
    0,
    0,
    -1.0,
    0,
    0.0,
    0,
    4.0,
    1.05,
    4.0,
    1
   ],
   "dimensions": [
    1.0,
    2.1,
    0
   ],
   "polygonCorners": [],
   "curve": null,
   "confidence": {
    "low": {}
   }
  }
 ],
 "floors": [
  {
   "story": 0,
   "category": {
    "floor": {}
   },
   "identifier": "A1000000-0000-4000-8000-000000000014",
   "completedEdges": [],
   "parentIdentifier": null,
   "transform": [
    1,
    0,
    0,
    0,
    0,
    0,
    -1,
    0,
    0,
    1,
    0,
    0,
    3,
    0,
    2.5,
    1
   ],
   "dimensions": [
    6,
    5,
    0
   ],
   "polygonCorners": [
    [
     -3,
     2.5,
     0
    ],
    [
     3,
     2.5,
     0
    ],
    [
     3,
     -0.5,
     0
    ],
    [
     1,
     -0.5,
     0
    ],
    [
     1,
     -2.5,
     0
    ],
    [
     -3,
     -2.5,
     0
    ]
   ],
   "curve": null,
   "confidence": {
    "high": {}
   }
  }
 ],
 "objects": [
  {
   "story": 0,
   "category": {
    "table": {}
   },
   "identifier": "A1000000-0000-4000-8000-000000000021",
   "parentIdentifier": null,
   "transform": [
    1,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    1,
    0,
    2,
    0.37,
    2,
    1
   ],
   "dimensions": [
    1.6,
    0.74,
    0.8
   ],
   "attributes": {
    "TableShapeType": "rectangular",
    "TableType": "unidentified"
   },
   "confidence": {
    "high": {}
   }
  },
  {
   "story": 0,
   "category": {
    "storage": {}
   },
   "identifier": "A1000000-0000-4000-8000-000000000022",
   "parentIdentifier": null,
   "transform": [
    1,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    1,
    0,
    5.6,
    0.9,
    1.5,
    1
   ],
   "dimensions": [
    0.6,
    1.8,
    1.0
   ],
   "attributes": {},
   "confidence": {
    "high": {}
   }
  }
 ],
 "sections": [],
 "referenceOriginTransform": [
  1,
  0,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  0,
  1
 ]
}
"""#

    static var data: Data { Data(json.utf8) }
}
