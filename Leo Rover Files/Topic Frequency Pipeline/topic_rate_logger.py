#!/usr/bin/env python3
"""
topic_rate_logger.py - Discover ROS 2 topics, subscribe to each, and log
message counts and rates to a CSV file at a fixed interval until halted.

Usage:
  python3 topic_rate_logger.py
  python3 topic_rate_logger.py --ros-args -p interval:=1.0 -p output:=rates.csv \
      -p exclude:="['/camera/.*', '/parameter_events', '/rosout']"

Parameters:
  interval        (float)  seconds between CSV rows (default 1.0)
  discovery_period(float)  seconds between topic re-discovery (default 5.0)
  output          (str)    CSV path (default topic_rates_<timestamp>.csv)
  include         (str[])  regexes; if non-empty, only matching topics are monitored
  exclude         (str[])  regexes of topics to skip (default /rosout, /parameter_events)

CSV columns (one row per topic per interval):
  wall_time, elapsed_s, topic, type, count, rate_hz, total, publishers
"""
import csv
import re
import time
from datetime import datetime

import rclpy
from rclpy.executors import ExternalShutdownException
from rclpy.node import Node
from rclpy.qos import (QoSProfile, ReliabilityPolicy, DurabilityPolicy,
                       HistoryPolicy)
from rosidl_runtime_py.utilities import get_message


class TopicRateLogger(Node):
    def __init__(self):
        super().__init__('topic_rate_logger')
        self.declare_parameter('interval', 1.0)
        self.declare_parameter('discovery_period', 5.0)
        self.declare_parameter(
            'output', f"topic_rates_{datetime.now():%Y%m%d_%H%M%S}.csv")
        self.declare_parameter('include', [''])
        self.declare_parameter('exclude', ['/rosout', '/parameter_events'])

        self.interval = self.get_parameter('interval').value
        out = self.get_parameter('output').value
        self.include = [re.compile(p) for p in
                        self.get_parameter('include').value if p]
        self.exclude = [re.compile(p) for p in
                        self.get_parameter('exclude').value if p]

        self.subs = {}      # topic -> subscription
        self.types = {}     # topic -> type string
        self.counts = {}    # topic -> count in current interval
        self.totals = {}    # topic -> total count
        self.pubs = {}      # topic -> last known publisher count

        self.file = open(out, 'w', newline='')
        self.writer = csv.writer(self.file)
        self.writer.writerow(['wall_time', 'elapsed_s', 'topic', 'type',
                              'count', 'rate_hz', 'total', 'publishers'])
        self.file.flush()

        self.t0 = time.monotonic()
        self.last = self.t0
        self.discover()
        self.create_timer(self.get_parameter('discovery_period').value,
                          self.discover)
        self.create_timer(self.interval, self.write_row)
        self.get_logger().info(f'Logging to {out} every {self.interval} s')

    def wanted(self, topic):
        if self.include and not any(p.fullmatch(topic) for p in self.include):
            return False
        return not any(p.fullmatch(topic) for p in self.exclude)

    def qos_for(self, topic):
        """Best effort if any publisher is best effort, so we match all."""
        infos = self.get_publishers_info_by_topic(topic)
        best_effort = any(i.qos_profile.reliability ==
                          ReliabilityPolicy.BEST_EFFORT for i in infos)
        return QoSProfile(
            history=HistoryPolicy.KEEP_LAST, depth=10,
            reliability=(ReliabilityPolicy.BEST_EFFORT if best_effort
                         else ReliabilityPolicy.RELIABLE),
            durability=DurabilityPolicy.VOLATILE)

    def discover(self):
        for topic, types in self.get_topic_names_and_types():
            if topic in self.subs or not self.wanted(topic):
                continue
            infos = self.get_publishers_info_by_topic(topic)
            if not infos:
                continue  # wait until a publisher exists to pick QoS
            try:
                msg_type = get_message(types[0])
            except Exception as e:  # type not installed in this environment
                self.get_logger().warn(f'Skipping {topic} ({types[0]}): {e}')
                self.subs[topic] = None
                continue
            self.counts[topic] = 0
            self.totals[topic] = 0
            self.types[topic] = types[0]
            self.pubs[topic] = len(infos)
            # raw=True: receive serialized bytes, no deserialization cost
            self.subs[topic] = self.create_subscription(
                msg_type, topic, self.make_cb(topic), self.qos_for(topic),
                raw=True)
            self.get_logger().info(f'Subscribed to {topic} [{types[0]}]')

    def make_cb(self, topic):
        def cb(_msg):
            self.counts[topic] += 1
        return cb

    def publisher_count(self, topic):
        """Current publisher count, or the last known one after shutdown."""
        try:
            self.pubs[topic] = self.count_publishers(topic)
        except Exception:
            if self.context.ok():
                raise
            # Ctrl-C shuts ROS down before close() writes the last interval
        return self.pubs[topic]

    def write_row(self):
        now = time.monotonic()
        dt = now - self.last
        self.last = now
        wall = datetime.now().isoformat(timespec='milliseconds')
        elapsed = round(now - self.t0, 3)
        for topic in sorted(self.counts):
            c = self.counts[topic]
            self.totals[topic] += c
            self.counts[topic] = 0
            self.writer.writerow([
                wall, elapsed, topic, self.types[topic], c,
                round(c / dt, 3) if dt > 0 else 0.0, self.totals[topic],
                self.publisher_count(topic)])
        self.file.flush()

    def close(self):
        if not self.file.closed:
            try:
                self.write_row()
            finally:
                self.file.close()


def main():
    rclpy.init()
    node = TopicRateLogger()
    try:
        rclpy.spin(node)
    except (KeyboardInterrupt, ExternalShutdownException):
        pass
    finally:
        node.close()
        node.destroy_node()
        if rclpy.ok():
            rclpy.shutdown()


if __name__ == '__main__':
    main()
