import { Controller } from "@hotwired/stimulus";
import * as d3 from "d3";
import {
  CHART_TOOLTIP_CLASSES,
  CHART_TOOLTIP_CONTEXT_CLASSES,
  CHART_TOOLTIP_VALUE_CLASSES,
} from "utils/chart_tooltip";

const parseTime = (value) => new Date(value);

export default class extends Controller {
  static values = {
    data: Object,
    currency: { type: String, default: "EGP" },
  };

  _resizeObserver = null;

  connect() {
    this._install();
    this._resizeObserver = new ResizeObserver(() => this._reinstall());
    this._resizeObserver.observe(this.element);
  }

  disconnect() {
    this._teardown();
    this._resizeObserver?.disconnect();
  }

  _reinstall = () => {
    this._teardown();
    this._install();
  };

  _teardown() {
    d3.select(this.element).selectAll("*").remove();
  }

  _install() {
    const width = this.element.clientWidth;
    const height = this.element.clientHeight;
    const points = this.dataValue?.points || [];
    if (width < 50 || height < 50 || points.length < 2) return;

    const margin = { top: 12, right: 12, bottom: 28, left: 56 };
    const innerWidth = width - margin.left - margin.right;
    const innerHeight = height - margin.top - margin.bottom;
    const parsed = points.map((point) => ({
      date: parseTime(point.date),
      buy: Number(point.buy),
      sell: Number(point.sell),
    }));

    const svg = d3
      .select(this.element)
      .append("svg")
      .attr("width", width)
      .attr("height", height)
      .attr("viewBox", [0, 0, width, height]);

    const group = svg
      .append("g")
      .attr("transform", `translate(${margin.left},${margin.top})`);

    const x = d3
      .scaleTime()
      .domain(d3.extent(parsed, (d) => d.date))
      .range([0, innerWidth]);

    const yMin = d3.min(parsed, (d) => Math.min(d.buy, d.sell));
    const yMax = d3.max(parsed, (d) => Math.max(d.buy, d.sell));
    const padding = (yMax - yMin) * 0.08 || yMax * 0.05 || 1;
    const y = d3
      .scaleLinear()
      .domain([yMin - padding, yMax + padding])
      .nice()
      .range([innerHeight, 0]);

    const styles = getComputedStyle(this.element);
    const buyColor =
      styles.getPropertyValue("--color-success").trim() || "currentColor";
    const sellColor =
      styles.getPropertyValue("--color-warning").trim() || "currentColor";
    const axisColor =
      styles.getPropertyValue("--color-secondary") || "currentColor";

    group
      .append("g")
      .attr("transform", `translate(0,${innerHeight})`)
      .attr("color", axisColor)
      .call(d3.axisBottom(x).ticks(4).tickSizeOuter(0));

    group
      .append("g")
      .attr("color", axisColor)
      .call(d3.axisLeft(y).ticks(4).tickSizeOuter(0));

    const line = (key) =>
      d3
        .line()
        .x((d) => x(d.date))
        .y((d) => y(d[key]));

    group
      .append("path")
      .datum(parsed)
      .attr("fill", "none")
      .attr("stroke", buyColor)
      .attr("stroke-width", 2)
      .attr("d", line("buy"));

    group
      .append("path")
      .datum(parsed)
      .attr("fill", "none")
      .attr("stroke", sellColor)
      .attr("stroke-width", 2)
      .attr("stroke-dasharray", "4 3")
      .attr("d", line("sell"));

    const tooltip = d3
      .select(this.element)
      .append("div")
      .attr("class", CHART_TOOLTIP_CLASSES)
      .style("opacity", 0);

    const bisect = d3.bisector((d) => d.date).left;
    svg
      .append("rect")
      .attr("transform", `translate(${margin.left},${margin.top})`)
      .attr("width", innerWidth)
      .attr("height", innerHeight)
      .attr("fill", "transparent")
      .on("mousemove", (event) => {
        const [mx] = d3.pointer(event, group.node());
        const date = x.invert(mx);
        const index = Math.min(
          parsed.length - 1,
          Math.max(0, bisect(parsed, date)),
        );
        const point = parsed[index];
        tooltip
          .style("opacity", 1)
          .style("left", `${event.offsetX + 12}px`)
          .style("top", `${event.offsetY + 12}px`)
          .html(
            `<div class="${CHART_TOOLTIP_CONTEXT_CLASSES}">${point.date.toLocaleString()}</div>
             <div class="${CHART_TOOLTIP_VALUE_CLASSES}">${this.dataValue.buy_label}: ${point.buy} ${this.currencyValue}</div>
             <div class="${CHART_TOOLTIP_VALUE_CLASSES}">${this.dataValue.sell_label}: ${point.sell} ${this.currencyValue}</div>`,
          );
      })
      .on("mouseleave", () => tooltip.style("opacity", 0));
  }
}
