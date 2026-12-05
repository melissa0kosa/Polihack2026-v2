"""Course knowledge graph (#173): links between the key concepts of a course's lectures."""

from app.graph.links import GRAPH_VERSION, LectureGraph, build_lecture_graph

__all__ = ["GRAPH_VERSION", "LectureGraph", "build_lecture_graph"]
